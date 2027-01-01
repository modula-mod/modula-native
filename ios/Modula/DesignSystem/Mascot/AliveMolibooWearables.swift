import SwiftUI

// Moliboo wearables V2A (2026-12-13) — cosmetic clothes for the DNA
// resident, fitted to the evaluated alive rig. Original Modula art only.
//
// One coordinate system: rig anchors are evaluated onto the finished bone
// world transforms (springs/gaze already baked in), wearable layers join
// the renderer's single draw-order list, and two-pass pieces (scarf, cape,
// satchel, aura) are first class. The fit table is enforced here and again
// in the renderer, so a lying store can never give a wisp boots, cover a
// sprite's wings with a cape, or invent legs for a floater.
//
// Cosmetic only, by construction: an item has no stats, price, currency,
// rarity, ownership or identity field. DNA, crest, ears, wings, tail,
// palette and certificate are untouched; removing everything returns the
// exact original being. Canvas geometry, stated plainly: good Modula
// vector with matte material shading, not watercolour. `ref` is the seam
// a painterly raster layer can replace later without changing anchors,
// order, bounds or saved outfits.

enum ResidentWearableSlot: String, CaseIterable, Codable, Sendable {
    case head, face, neck, body, satchel, back, hand, feet, tail, aura
}

/// The eight categories a person sees. Satchel and back share a rail but
/// are two equip slots, so a cape and a satchel can be worn together.
enum ResidentWardrobeCategory: String, CaseIterable, Identifiable, Sendable {
    case head, face, neck, body, satchelAndBack, hand, feetAndTail, auraAndScene
    var id: String { rawValue }
    var title: String {
        switch self {
        case .head: "Head"
        case .face: "Face"
        case .neck: "Neck"
        case .body: "Body"
        case .satchelAndBack: "Satchel & back"
        case .hand: "Hand"
        case .feetAndTail: "Feet & tail"
        case .auraAndScene: "Aura & scene"
        }
    }
    var slots: [ResidentWearableSlot] {
        switch self {
        case .head: [.head]
        case .face: [.face]
        case .neck: [.neck]
        case .body: [.body]
        case .satchelAndBack: [.satchel, .back]
        case .hand: [.hand]
        case .feetAndTail: [.feet, .tail]
        case .auraAndScene: [.aura]
        }
    }
}

/// Item IDs only, so a saved look survives art updates.
struct ResidentOutfit: Equatable, Codable, Sendable {
    var items: [ResidentWearableSlot: String] = [:]
    static let bare = ResidentOutfit()
    var isBare: Bool { items.isEmpty }

    /// Drop unknown IDs, wrong-slot IDs and anything the fit table refuses.
    func sanitised(family: String) -> ResidentOutfit {
        var kept: [ResidentWearableSlot: String] = [:]
        for (slot, id) in items {
            guard let item = ResidentWearablesCatalogue.item(id: id),
                  item.slot == slot, item.fits.contains(family) else { continue }
            kept[slot] = id
        }
        return ResidentOutfit(items: kept)
    }
}

struct WearableMotion: Equatable, Sendable {
    var time: Double = 0
    var animated = true
    var lowPower = false
    static let still = WearableMotion(time: 0, animated: false)
    /// Seconds a painter may use; a still pose is always time zero.
    var t: Double { animated ? time : 0 }
}

struct ResidentWearableItem: Identifiable, Sendable {
    struct Layer: Sendable {
        var ref: String
        /// A rig anchor ID, or "bone:footL" for a bone that moves alone.
        var anchor: String
        var offset = MolibooRigPoint(x: 0, y: 0)
        var width: Double
        var height: Double
        var drawOrder: Double
        /// Fraction of the bone rotation kept (1 cloth, 0.3 a hanging lantern).
        var rotation: Double = 1
        /// 0 rigid … 1 full bone squash.
        var squash: Double = 0.6
        var widthFollowsSilhouette = false
        var familyOffsets: [String: MolibooRigPoint] = [:]
        var familyWidths: [String: Double] = [:]
    }
    var id: String
    var slot: ResidentWearableSlot
    var name: String
    var plainSentence: String
    var symbol: String
    var fits: Set<String>
    var layers: [Layer]
    /// Rest-pose extent in figure units around the centre, mirrored.
    var extent: CGRect
}

enum ResidentWearablesCatalogue {
    static let floating = "floatingBlob", sprite = "spriteWinged"
    static let wisp = "wispDrop", cub = "cub"
    static let all: Set<String> = [floating, sprite, wisp, cub]
    static let bodied: Set<String> = [floating, sprite, cub]

    private static func p(_ x: Double, _ y: Double) -> MolibooRigPoint { .init(x: x, y: y) }
    private static func ext(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> CGRect {
        CGRect(x: x, y: y, width: w, height: h)
    }

    static let items: [ResidentWearableItem] = [
        .init(id: "mosslight-flower-crown", slot: .head, name: "Mosslight flower crown",
              plainSentence: "A vine crown with cream and blush flowers.",
              symbol: "camera.macro", fits: all,
              layers: [.init(ref: "crown", anchor: "headTop", offset: p(0, 0.06), width: 0.74, height: 0.24,
                             drawOrder: 34, squash: 0.5, widthFollowsSilhouette: true,
                             familyOffsets: [wisp: p(0, 0.09)],
                             familyWidths: [cub: 0.64, wisp: 0.58])],
              extent: ext(-0.42, -0.54, 0.84, 0.30)),
        .init(id: "lantern-moon-circlet", slot: .head, name: "Lantern moon circlet",
              plainSentence: "A thin brass circlet with a crescent and one small gem.",
              symbol: "moon.stars", fits: all,
              layers: [.init(ref: "circlet", anchor: "headTop", offset: p(0, 0.08), width: 0.68, height: 0.24,
                             drawOrder: 34, squash: 0.4, widthFollowsSilhouette: true,
                             familyOffsets: [wisp: p(0, 0.11)],
                             familyWidths: [cub: 0.60, wisp: 0.54])],
              extent: ext(-0.38, -0.52, 0.76, 0.32)),
        .init(id: "round-brass-glasses", slot: .face, name: "Round brass glasses",
              plainSentence: "Round brass rims with clear lenses.",
              symbol: "eyeglasses", fits: all,
              layers: [.init(ref: "glasses", anchor: "face", offset: p(0, -0.01), width: 0.72, height: 0.30,
                             drawOrder: 26, squash: 0.3,
                             familyOffsets: [wisp: p(0, -0.04)],
                             familyWidths: [wisp: 0.62])],
              extent: ext(-0.48, -0.18, 0.96, 0.34)),
        .init(id: "teal-explorer-scarf", slot: .neck, name: "Teal explorer scarf",
              plainSentence: "A knitted teal scarf, wrapped in front with its tail behind.",
              symbol: "wind", fits: bodied,
              layers: [
                .init(ref: "scarfTail", anchor: "back", offset: p(0.38, 0.30), width: 0.20, height: 0.44,
                      drawOrder: -12, rotation: 0.7, squash: 1),
                .init(ref: "scarf", anchor: "neck", offset: p(0, 0.11), width: 0.72, height: 0.20,
                      drawOrder: 18, squash: 0.9, widthFollowsSilhouette: true)],
              extent: ext(-0.50, 0.10, 1.0, 0.56)),
        .init(id: "compass-satchel", slot: .satchel, name: "Compass satchel",
              plainSentence: "A brown cross-body satchel with a brass compass on the flap.",
              symbol: "bag", fits: bodied,
              layers: [
                .init(ref: "strap", anchor: "chest", offset: p(0, 0.12), width: 0.84, height: 0.36,
                      drawOrder: 8, squash: 0.9, widthFollowsSilhouette: true,
                      familyOffsets: [sprite: p(0, 0.15)]),
                .init(ref: "satchel", anchor: "waist", offset: p(-0.44, 0.14), width: 0.33, height: 0.29,
                      drawOrder: 14, rotation: 0.6, squash: 0.35)],
              extent: ext(-0.66, 0.02, 1.32, 0.62)),
        .init(id: "starlight-cape", slot: .back, name: "Starlight cape",
              plainSentence: "A deep indigo cape with small stars and a brass clasp.",
              symbol: "sparkles", fits: [floating, cub],
              layers: [
                .init(ref: "cape", anchor: "back", offset: p(0, 0.14), width: 1.28, height: 0.90,
                      drawOrder: -22, squash: 0.9, widthFollowsSilhouette: true),
                .init(ref: "capeClasp", anchor: "chest", offset: p(0, 0.08), width: 0.34, height: 0.12,
                      drawOrder: 17, squash: 0.6)],
              extent: ext(-0.67, -0.36, 1.34, 1.0)),
        .init(id: "cream-capelet", slot: .body, name: "Cream capelet",
              plainSentence: "A short cream shoulder capelet with a scalloped hem.",
              symbol: "tshirt", fits: bodied,
              layers: [.init(ref: "capelet", anchor: "chest", offset: p(0, 0.10), width: 0.84, height: 0.29,
                             drawOrder: 6, squash: 0.9, widthFollowsSilhouette: true,
                             familyWidths: [sprite: 0.80])],
              extent: ext(-0.48, 0.12, 0.96, 0.42)),
        .init(id: "warm-hand-lantern", slot: .hand, name: "Warm hand lantern",
              plainSentence: "A brass lantern with a warm flame, carried at your side.",
              symbol: "lamp.desk", fits: bodied,
              layers: [.init(ref: "lantern", anchor: "handR", offset: p(0.17, 0.02), width: 0.26, height: 0.40,
                             drawOrder: 30, rotation: 0.25, squash: 0.25,
                             familyOffsets: [cub: p(0.14, -0.02)])],
              extent: ext(-0.72, 0.08, 1.44, 0.62)),
        .init(id: "cub-explorer-boots", slot: .feet, name: "Cub explorer boots",
              plainSentence: "Sturdy brown boots for small feet.",
              symbol: "shoeprints.fill", fits: [cub],
              layers: [
                .init(ref: "boot", anchor: "bone:footL", offset: p(0, -0.01), width: 0.31, height: 0.19,
                      drawOrder: -9, squash: 0.3),
                .init(ref: "boot", anchor: "bone:footR", offset: p(0, -0.01), width: 0.31, height: 0.19,
                      drawOrder: -9, squash: 0.3)],
              extent: ext(-0.46, 0.38, 0.92, 0.26)),
        .init(id: "firefly-aura", slot: .aura, name: "Firefly aura",
              plainSentence: "A few warm fireflies and stars drifting around you.",
              symbol: "lightspectrum.horizontal", fits: all,
              layers: [
                .init(ref: "auraBack", anchor: "aura", width: 1.62, height: 1.30,
                      drawOrder: -35, rotation: 0, squash: 0),
                .init(ref: "auraFront", anchor: "aura", width: 1.62, height: 1.30,
                      drawOrder: 36, rotation: 0, squash: 0)],
              extent: ext(-0.82, -0.76, 1.64, 1.38)),
    ]

    static func item(id: String) -> ResidentWearableItem? { items.first { $0.id == id } }
    static func items(family: String) -> [ResidentWearableItem] { items.filter { $0.fits.contains(family) } }
    static func categories(family: String) -> [ResidentWardrobeCategory] {
        ResidentWardrobeCategory.allCases.filter { category in
            items.contains { $0.fits.contains(family) && category.slots.contains($0.slot) }
        }
    }
    static func items(category: ResidentWardrobeCategory, family: String) -> [ResidentWearableItem] {
        items.filter { $0.fits.contains(family) && category.slots.contains($0.slot) }
    }

    /// Bare envelope ∪ sanitised item extents, in figure units.
    static func outfitExtent(_ outfit: ResidentOutfit, family: String) -> CGRect {
        var rect = CGRect(x: -0.72, y: -0.84, width: 1.44, height: 1.46)
        for id in outfit.sanitised(family: family).items.values {
            if let item = item(id: id) { rect = rect.union(item.extent) }
        }
        return rect
    }
}

// MARK: - Evaluated anchors

enum ResidentWearableAnchors {
    private static let sideBones: Set<String> =
        ["armL", "armR", "wingL", "wingR", "earL", "earR", "tail", "handL", "handR"]

    /// Compose a rig anchor (or "bone:<id>") onto the finished bone world
    /// transform, mirroring the renderer's silhouette rules exactly: body
    /// offsets scale, side appendages move with body width, face and feet
    /// are never stretched. Springs are already in the bone, so
    /// `inheritSpring` is not re-applied; rigid items get their calm from
    /// squash damping. Nil for a missing bone — never drawn at the origin.
    static func world(_ anchorID: String, rig: MolibooRig, frame: MolibooRigFrame,
                      style: AliveMolibooFigureStyle) -> MolibooRigTransform? {
        let boneID: String, raw: MolibooRigPoint, extraRotation: Double
        if anchorID.hasPrefix("bone:") {
            boneID = String(anchorID.dropFirst(5)); raw = .init(x: 0, y: 0); extraRotation = 0
        } else {
            guard let anchor = (rig.anchors ?? []).first(where: { $0.id == anchorID }) else { return nil }
            boneID = anchor.bone
            raw = .init(x: anchor.x ?? 0, y: anchor.y ?? 0)
            extraRotation = anchor.rotationDeg ?? 0
        }
        guard var bone = frame.world[boneID] else { return nil }
        var offset = raw
        if boneID == "body" {
            offset = .init(x: raw.x * style.scaleX, y: raw.y * style.scaleY)
        } else if sideBones.contains(boneID) {
            bone.x *= style.scaleX
        }
        let radians = bone.rotationDeg * .pi / 180
        let ox = offset.x * bone.scaleX, oy = offset.y * bone.scaleY
        return MolibooRigTransform(
            x: bone.x + ox * cos(radians) - oy * sin(radians),
            y: bone.y + ox * sin(radians) + oy * cos(radians),
            rotationDeg: bone.rotationDeg + extraRotation,
            scaleX: bone.scaleX, scaleY: bone.scaleY, opacity: bone.opacity)
    }

    /// A layer offset, rotated with its anchor so cloth stays on a leaning body.
    static func applying(_ offset: MolibooRigPoint, to world: MolibooRigTransform) -> MolibooRigTransform {
        var result = world
        let radians = world.rotationDeg * .pi / 180
        result.x += offset.x * cos(radians) - offset.y * sin(radians)
        result.y += offset.x * sin(radians) + offset.y * cos(radians)
        return result
    }
}

// MARK: - Matte material painters

enum ResidentWearablePainter {
    private static func c(_ r: Double, _ g: Double, _ b: Double) -> Color { Color(red: r, green: g, blue: b) }
    private static var brass: Color { c(0.78, 0.58, 0.24) }
    private static var brassDark: Color { c(0.45, 0.31, 0.12) }
    private static var brassLight: Color { c(0.96, 0.82, 0.48) }
    private static var leather: Color { c(0.55, 0.36, 0.22) }
    private static var leatherDark: Color { c(0.34, 0.21, 0.13) }
    private static var leatherLight: Color { c(0.74, 0.52, 0.34) }
    private static var teal: Color { c(0.10, 0.48, 0.50) }
    private static var tealDark: Color { c(0.05, 0.30, 0.34) }
    private static var tealLight: Color { c(0.30, 0.68, 0.66) }
    private static var cream: Color { c(0.96, 0.90, 0.78) }
    private static var creamDark: Color { c(0.76, 0.66, 0.52) }
    private static var indigo: Color { c(0.20, 0.20, 0.45) }
    private static var indigoDark: Color { c(0.11, 0.11, 0.30) }
    private static var moss: Color { c(0.25, 0.45, 0.28) }
    private static var mossDark: Color { c(0.14, 0.30, 0.19) }

    private static func rect(_ w: Double, _ h: Double, dx: Double = 0, dy: Double = 0) -> CGRect {
        CGRect(x: -w / 2 + dx, y: -h / 2 + dy, width: w, height: h)
    }
    private static func matte(_ light: Color, _ mid: Color, _ dark: Color,
                              w: Double, h: Double) -> GraphicsContext.Shading {
        .linearGradient(Gradient(stops: [.init(color: light, location: 0),
                                         .init(color: mid, location: 0.45),
                                         .init(color: dark, location: 1)]),
                        startPoint: CGPoint(x: -w / 2, y: -h / 2),
                        endPoint: CGPoint(x: w / 2, y: h / 2))
    }
    private static func radial(_ stops: [(Color, Double)], _ centre: CGPoint,
                               _ radius: Double) -> GraphicsContext.Shading {
        .radialGradient(Gradient(stops: stops.map { .init(color: $0.0, location: $0.1) }),
                        center: centre, startRadius: 0, endRadius: CGFloat(radius))
    }
    private static func outline(_ path: Path, _ colour: Color, _ f: Double, in ctx: GraphicsContext) {
        ctx.stroke(path, with: .color(colour.opacity(0.62)), lineWidth: max(1, f * 0.009))
    }
    private static func shade(w: Double, h: Double, dy: Double, in ctx: GraphicsContext) {
        ctx.fill(Path(ellipseIn: rect(w, h, dy: dy)), with: radial(
            [(c(0.12, 0.08, 0.14).opacity(0.28), 0), (.clear, 1)],
            CGPoint(x: 0, y: dy), w * 0.55))
    }
    private static func star(_ r: Double, at p: CGPoint) -> Path {
        var path = Path()
        for i in 0..<8 {
            let a = Double(i) * .pi / 4 - .pi / 2
            let d = i.isMultiple(of: 2) ? r : r * 0.32
            let point = CGPoint(x: p.x + CGFloat(cos(a) * d), y: p.y + CGFloat(sin(a) * d))
            i == 0 ? path.move(to: point) : path.addLine(to: point)
        }
        path.closeSubpath(); return path
    }

    /// Draw one layer in local points. `f` is the figure size; detail fades
    /// below 56pt rather than turning to noise, and aura-front is dropped.
    static func draw(ref: String, in ctx: GraphicsContext, w: Double, h: Double, f: Double,
                     style: AliveMolibooFigureStyle, family: String, motion: WearableMotion) {
        let detail = f >= 56
        let accent = style.palette.accent.color
        // Soft ambient contact shadow beneath worn headpieces/neckpieces so
        // crowns, hats, and scarves wrap naturally onto the 3D-shaded figure.
        if detail, ref != "aura", !ref.hasPrefix("aura") {
            let shadowW = max(w * 0.92, f * 0.28)
            let shadowH = max(h * 0.26, f * 0.065)
            ctx.fill(
                Path(ellipseIn: rect(shadowW, shadowH, dy: h * 0.34)),
                with: .radialGradient(
                    Gradient(colors: [Color.black.opacity(0.24), Color.black.opacity(0.08), .clear]),
                    center: CGPoint(x: 0, y: h * 0.34),
                    startRadius: 0,
                    endRadius: CGFloat(shadowW * 0.56)
                )
            )
        }
        switch ref {
        case "crown":
            var vine = Path()
            vine.move(to: CGPoint(x: -w / 2, y: h * 0.34))
            vine.addQuadCurve(to: CGPoint(x: w / 2, y: h * 0.34), control: CGPoint(x: 0, y: -h * 0.72))
            ctx.stroke(vine, with: .color(mossDark),
                       style: StrokeStyle(lineWidth: max(2, f * 0.020), lineCap: .round))
            ctx.stroke(vine, with: .color(moss),
                       style: StrokeStyle(lineWidth: max(1.2, f * 0.011), lineCap: .round))
            // Leaves, then five flowers along the arc; the bud pokes through.
            for (i, x) in [-0.42, -0.21, 0.0, 0.21, 0.42].enumerated() {
                let y = h * (0.30 - (0.25 - x * x) * 1.55)
                for side in [-1.0, 1.0] {
                    var leaf = ctx
                    leaf.translateBy(x: CGFloat(w * x + side * f * 0.045), y: CGFloat(y + f * 0.018))
                    leaf.rotate(by: .degrees(side * 38 + x * 40))
                    leaf.fill(Path(ellipseIn: rect(f * 0.105, f * 0.040)),
                              with: matte(c(0.42, 0.62, 0.38), moss, mossDark, w: f * 0.1, h: f * 0.04))
                }
                let centre = CGPoint(x: w * x, y: y - f * 0.012)
                let petal = [cream, c(0.98, 0.76, 0.76), c(1, 0.88, 0.70), c(0.98, 0.76, 0.76), cream][i]
                let r = f * (i == 2 ? 0.062 : 0.055)
                for k in 0..<5 {
                    let a = Double(k) * 2 * .pi / 5 - .pi / 2
                    var pctx = ctx
                    pctx.translateBy(x: centre.x + CGFloat(cos(a) * r * 0.72),
                                     y: centre.y + CGFloat(sin(a) * r * 0.72))
                    pctx.rotate(by: .radians(a))
                    let path = Path(ellipseIn: rect(r * 1.25, r * 0.82))
                    pctx.fill(path, with: .color(petal))
                    if detail { pctx.stroke(path, with: .color(c(0.72, 0.52, 0.44).opacity(0.45)), lineWidth: 1) }
                }
                ctx.fill(Path(ellipseIn: rect(r * 0.72, r * 0.72, dx: Double(centre.x), dy: Double(centre.y))),
                         with: .color(i == 2 ? accent : c(0.96, 0.74, 0.30)))
            }
            if detail {
                for x in [-0.31, 0.31] {
                    ctx.fill(Path(ellipseIn: rect(f * 0.035, f * 0.035, dx: w * x, dy: h * 0.02)),
                             with: .color(c(0.62, 0.24, 0.30)))
                }
            }
        case "circlet":
            var band = Path()
            band.move(to: CGPoint(x: -w / 2, y: h * 0.36))
            band.addQuadCurve(to: CGPoint(x: w / 2, y: h * 0.36), control: CGPoint(x: 0, y: -h * 0.62))
            ctx.stroke(band, with: .color(brassDark), style: StrokeStyle(lineWidth: max(2.4, f * 0.016), lineCap: .round))
            ctx.stroke(band, with: .color(brassLight), style: StrokeStyle(lineWidth: max(1.2, f * 0.008), lineCap: .round))
            // Crescent at the centre, gem below it — above the brows, never between eyes.
            var moon = Path()
            moon.addEllipse(in: rect(f * 0.13, f * 0.13, dy: -h * 0.18))
            moon.addEllipse(in: rect(f * 0.115, f * 0.115, dx: f * 0.045, dy: -h * 0.24))
            ctx.fill(moon, with: .color(brassLight), style: FillStyle(eoFill: true))
            ctx.fill(star(f * 0.045, at: CGPoint(x: w * 0.24, y: -h * 0.02)), with: .color(brassLight))
            ctx.fill(star(f * 0.035, at: CGPoint(x: -w * 0.26, y: h * 0.04)), with: .color(brass))
            var drop = Path()
            drop.move(to: CGPoint(x: 0, y: -h * 0.02)); drop.addLine(to: CGPoint(x: 0, y: h * 0.20))
            ctx.stroke(drop, with: .color(brassDark), lineWidth: max(1, f * 0.006))
            ctx.fill(Path(ellipseIn: rect(f * 0.055, f * 0.075, dy: h * 0.30)), with: radial(
                [(.white.opacity(0.9), 0), (accent, 0.45), (style.palette.accentDark.color, 1)],
                CGPoint(x: -f * 0.01, y: h * 0.26), f * 0.05))
        case "glasses":
            let eyeX = family == ResidentWearablesCatalogue.wisp ? 0.16 : 0.185
            let r = f * 0.128
            for side in [-1.0, 1.0] {
                let centre = CGPoint(x: side * eyeX * f, y: 0)
                let rim = Path(ellipseIn: rect(r * 2, r * 2, dx: Double(centre.x)))
                ctx.fill(rim, with: .color(.white.opacity(0.07)))
                ctx.stroke(rim, with: .color(brassDark), lineWidth: max(2, f * 0.017))
                ctx.stroke(rim, with: .color(brass), lineWidth: max(1.2, f * 0.010))
                if detail {
                    var streak = Path()
                    streak.move(to: CGPoint(x: centre.x - CGFloat(r * 0.55), y: CGFloat(r * 0.45)))
                    streak.addLine(to: CGPoint(x: centre.x - CGFloat(r * 0.05), y: CGFloat(-r * 0.55)))
                    ctx.stroke(streak, with: .color(.white.opacity(0.28)),
                               style: StrokeStyle(lineWidth: max(1.5, f * 0.012), lineCap: .round))
                    var temple = Path()
                    temple.move(to: CGPoint(x: centre.x + CGFloat(side * r), y: CGFloat(-r * 0.25)))
                    temple.addQuadCurve(to: CGPoint(x: side * f * 0.47, y: f * 0.015),
                                        control: CGPoint(x: side * f * 0.42, y: -f * 0.045))
                    ctx.stroke(temple, with: .color(brassDark.opacity(0.85)),
                               style: StrokeStyle(lineWidth: max(1.4, f * 0.009), lineCap: .round))
                }
            }
            var bridge = Path()
            bridge.move(to: CGPoint(x: -eyeX * f + r * 0.92, y: -r * 0.35))
            bridge.addQuadCurve(to: CGPoint(x: eyeX * f - r * 0.92, y: -r * 0.35),
                                control: CGPoint(x: 0, y: -r * 0.85))
            ctx.stroke(bridge, with: .color(brassDark),
                       style: StrokeStyle(lineWidth: max(1.6, f * 0.011), lineCap: .round))
        case "scarfTail":
            var c2 = ctx
            c2.rotate(by: .degrees(10 + (motion.animated ? sin(motion.t * 1.4) * 3 : 0)))
            var tail = Path()
            tail.move(to: CGPoint(x: -w / 2, y: -h / 2))
            tail.addQuadCurve(to: CGPoint(x: w / 2, y: -h / 2), control: CGPoint(x: 0, y: -h * 0.58))
            tail.addQuadCurve(to: CGPoint(x: w * 0.34, y: h / 2), control: CGPoint(x: w * 0.62, y: h * 0.1))
            tail.addQuadCurve(to: CGPoint(x: -w * 0.40, y: h * 0.44), control: CGPoint(x: 0, y: h * 0.56))
            tail.addQuadCurve(to: CGPoint(x: -w / 2, y: -h / 2), control: CGPoint(x: -w * 0.60, y: 0))
            c2.fill(tail, with: matte(teal, tealDark, c(0.04, 0.24, 0.28), w: w, h: h))
            outline(tail, tealDark, f, in: c2)
            if detail { knit(in: c2, w: w, h: h, f: f, colour: tealLight.opacity(0.35)) }
        case "scarf":
            shade(w: w * 0.92, h: h * 0.7, dy: h * 0.42, in: ctx)
            // A band that follows the body: top edge dips under the mouth,
            // ends tuck at the sides, never a pointed oval.
            var wrap = Path()
            wrap.move(to: CGPoint(x: -w / 2, y: -h * 0.34))
            wrap.addQuadCurve(to: CGPoint(x: w / 2, y: -h * 0.34), control: CGPoint(x: 0, y: h * 0.10))
            wrap.addQuadCurve(to: CGPoint(x: w * 0.47, y: h * 0.22), control: CGPoint(x: w * 0.53, y: -h * 0.05))
            wrap.addQuadCurve(to: CGPoint(x: -w * 0.47, y: h * 0.22), control: CGPoint(x: 0, y: h * 0.78))
            wrap.addQuadCurve(to: CGPoint(x: -w / 2, y: -h * 0.34), control: CGPoint(x: -w * 0.53, y: -h * 0.05))
            ctx.fill(wrap, with: matte(tealLight, teal, tealDark, w: w, h: h))
            outline(wrap, tealDark, f, in: ctx)
            var clipped = ctx; clipped.clip(to: wrap)
            if detail { knit(in: clipped, w: w, h: h * 1.4, f: f, colour: tealLight.opacity(0.42)) }
            for x in [-0.28, -0.05, 0.18] {
                var fold = Path()
                fold.move(to: CGPoint(x: w * x, y: -h * 0.34))
                fold.addQuadCurve(to: CGPoint(x: w * (x + 0.05), y: h * 0.42),
                                  control: CGPoint(x: w * (x - 0.04), y: h * 0.05))
                clipped.stroke(fold, with: .color(tealDark.opacity(0.55)),
                               style: StrokeStyle(lineWidth: max(1.2, f * 0.009), lineCap: .round))
            }
            // Knot and a short fringed front tail, low and to one side.
            let knot = Path(ellipseIn: rect(f * 0.15, f * 0.115, dx: w * 0.25, dy: h * 0.18))
            ctx.fill(knot, with: matte(tealLight, teal, tealDark, w: f * 0.15, h: f * 0.12))
            outline(knot, tealDark, f, in: ctx)
            var front = Path()
            front.move(to: CGPoint(x: w * 0.17, y: h * 0.30))
            front.addLine(to: CGPoint(x: w * 0.33, y: h * 0.30))
            front.addQuadCurve(to: CGPoint(x: w * 0.35, y: h * 1.25), control: CGPoint(x: w * 0.37, y: h * 0.8))
            front.addQuadCurve(to: CGPoint(x: w * 0.19, y: h * 1.18), control: CGPoint(x: w * 0.27, y: h * 1.32))
            front.closeSubpath()
            ctx.fill(front, with: matte(tealLight, teal, tealDark, w: w * 0.2, h: h))
            outline(front, tealDark, f, in: ctx)
            if detail {
                for i in 0..<5 {
                    var fringe = Path()
                    let x = w * (0.20 + Double(i) * 0.035)
                    fringe.move(to: CGPoint(x: x, y: h * 1.22))
                    fringe.addLine(to: CGPoint(x: x, y: h * 1.42))
                    ctx.stroke(fringe, with: .color(tealDark), lineWidth: max(1, f * 0.006))
                }
            }
        case "strap":
            // Diagonal strap clipped to the body chord, right shoulder to left hip.
            var clipped = ctx
            clipped.clip(to: Path(ellipseIn: rect(w * 1.02, h * 2.1, dy: -h * 0.18)))
            var band = Path()
            band.move(to: CGPoint(x: w * 0.42, y: -h * 0.58))
            band.addLine(to: CGPoint(x: w * 0.49, y: -h * 0.40))
            band.addLine(to: CGPoint(x: -w * 0.37, y: h * 0.60))
            band.addLine(to: CGPoint(x: -w * 0.44, y: h * 0.42))
            band.closeSubpath()
            clipped.fill(band, with: matte(leatherLight, leather, leatherDark, w: w, h: h))
            outline(band, leatherDark, f, in: clipped)
            if detail {
                var stitch = Path()
                stitch.move(to: CGPoint(x: w * 0.45, y: -h * 0.52))
                stitch.addLine(to: CGPoint(x: -w * 0.39, y: h * 0.52))
                clipped.stroke(stitch, with: .color(cream.opacity(0.8)),
                               style: StrokeStyle(lineWidth: max(1, f * 0.006), dash: [f * 0.018, f * 0.014]))
            }
            var buckle = ctx
            buckle.translateBy(x: CGFloat(w * 0.10), y: CGFloat(h * 0.02)); buckle.rotate(by: .degrees(52))
            buckle.stroke(Path(roundedRect: rect(f * 0.085, f * 0.065), cornerRadius: f * 0.015),
                          with: .color(brass), lineWidth: max(1.6, f * 0.011))
        case "satchel":
            shade(w: w * 1.05, h: h * 0.5, dy: h * 0.52, in: ctx)
            let body = Path(roundedRect: rect(w, h), cornerRadius: f * 0.055)
            ctx.fill(body, with: matte(leatherLight, leather, leatherDark, w: w, h: h))
            outline(body, leatherDark, f, in: ctx)
            var flap = Path()
            flap.move(to: CGPoint(x: -w / 2, y: -h * 0.34))
            flap.addQuadCurve(to: CGPoint(x: w / 2, y: -h * 0.34), control: CGPoint(x: 0, y: -h * 0.58))
            flap.addQuadCurve(to: CGPoint(x: w * 0.46, y: h * 0.10), control: CGPoint(x: w * 0.52, y: -h * 0.05))
            flap.addQuadCurve(to: CGPoint(x: -w * 0.46, y: h * 0.10), control: CGPoint(x: 0, y: h * 0.30))
            flap.closeSubpath()
            ctx.fill(flap, with: matte(c(0.66, 0.45, 0.29), c(0.48, 0.31, 0.19), leatherDark, w: w, h: h))
            outline(flap, leatherDark, f, in: ctx)
            if detail {
                ctx.stroke(Path(roundedRect: rect(w * 0.88, h * 0.86), cornerRadius: f * 0.045),
                           with: .color(cream.opacity(0.65)),
                           style: StrokeStyle(lineWidth: max(1, f * 0.006), dash: [f * 0.016, f * 0.013]))
                // Compass medallion: brass ring, cream face, ticks, accent needle. No letters.
                let r = f * 0.072
                ctx.fill(Path(ellipseIn: rect(r * 2.2, r * 2.2, dy: h * 0.02)), with: .color(brassDark))
                ctx.fill(Path(ellipseIn: rect(r * 2, r * 2, dy: h * 0.02)), with: .color(brassLight))
                ctx.fill(Path(ellipseIn: rect(r * 1.66, r * 1.66, dy: h * 0.02)), with: .color(cream))
                for k in 0..<8 {
                    let a = Double(k) * .pi / 4
                    var tick = Path()
                    tick.move(to: CGPoint(x: cos(a) * r * 0.62, y: h * 0.02 + sin(a) * r * 0.62))
                    tick.addLine(to: CGPoint(x: cos(a) * r * 0.78, y: h * 0.02 + sin(a) * r * 0.78))
                    ctx.stroke(tick, with: .color(brassDark), lineWidth: max(1, f * 0.005))
                }
                var needle = Path()
                needle.move(to: CGPoint(x: r * 0.55, y: h * 0.02 - r * 0.55))
                needle.addLine(to: CGPoint(x: r * 0.12, y: h * 0.02 + r * 0.12))
                needle.addLine(to: CGPoint(x: -r * 0.55, y: h * 0.02 + r * 0.55))
                needle.addLine(to: CGPoint(x: -r * 0.12, y: h * 0.02 - r * 0.12))
                needle.closeSubpath()
                ctx.fill(needle, with: .color(accent))
                ctx.fill(Path(ellipseIn: rect(f * 0.028, f * 0.028, dy: h * 0.02)), with: .color(brassDark))
            }
            ctx.fill(Path(roundedRect: rect(f * 0.055, f * 0.075, dy: h * 0.34), cornerRadius: f * 0.012),
                     with: .color(brass))
        case "cape":
            let wave = motion.animated ? sin(motion.t * 1.2) * f * 0.008 : 0
            var cloth = Path()
            cloth.move(to: CGPoint(x: -w * 0.27, y: -h / 2))
            cloth.addQuadCurve(to: CGPoint(x: w * 0.27, y: -h / 2), control: CGPoint(x: 0, y: -h * 0.60))
            cloth.addCurve(to: CGPoint(x: w / 2, y: h * 0.40),
                           control1: CGPoint(x: w * 0.48, y: -h * 0.25), control2: CGPoint(x: w * 0.54, y: h * 0.08))
            cloth.addQuadCurve(to: CGPoint(x: w * 0.25, y: h * 0.48 + wave), control: CGPoint(x: w * 0.40, y: h * 0.56))
            cloth.addQuadCurve(to: CGPoint(x: 0, y: h * 0.44 - wave), control: CGPoint(x: w * 0.13, y: h * 0.38))
            cloth.addQuadCurve(to: CGPoint(x: -w * 0.25, y: h * 0.48 + wave), control: CGPoint(x: -w * 0.13, y: h * 0.56))
            cloth.addQuadCurve(to: CGPoint(x: -w / 2, y: h * 0.40), control: CGPoint(x: -w * 0.40, y: h * 0.38))
            cloth.addCurve(to: CGPoint(x: -w * 0.27, y: -h / 2),
                           control1: CGPoint(x: -w * 0.54, y: h * 0.08), control2: CGPoint(x: -w * 0.48, y: -h * 0.25))
            ctx.fill(cloth, with: matte(c(0.32, 0.32, 0.60), indigo, indigoDark, w: w, h: h))
            outline(cloth, indigoDark, f, in: ctx)
            var clipped = ctx; clipped.clip(to: cloth)
            for x in [-0.34, -0.12, 0.14, 0.36] {
                var fold = Path()
                fold.move(to: CGPoint(x: w * x * 0.6, y: -h * 0.46))
                fold.addQuadCurve(to: CGPoint(x: w * x, y: h * 0.5), control: CGPoint(x: w * x * 1.1, y: 0))
                clipped.stroke(fold, with: .color(indigoDark.opacity(0.6)),
                               style: StrokeStyle(lineWidth: max(1.4, f * 0.012), lineCap: .round))
            }
            if detail {
                for (x, y, r) in [(-0.40, -0.05, 0.030), (-0.30, 0.28, 0.038), (0.38, 0.02, 0.034),
                                  (0.30, 0.34, 0.028), (-0.08, 0.40, 0.026), (0.44, -0.28, 0.024),
                                  (-0.44, -0.30, 0.026)] {
                    clipped.fill(star(f * r, at: CGPoint(x: w * x, y: h * y)),
                                 with: .color(c(0.98, 0.86, 0.55).opacity(0.92)))
                }
            }
        case "capeClasp":
            var chain = Path()
            chain.move(to: CGPoint(x: -w / 2, y: -h * 0.2))
            chain.addQuadCurve(to: CGPoint(x: w / 2, y: -h * 0.2), control: CGPoint(x: 0, y: h * 0.9))
            ctx.stroke(chain, with: .color(brassDark),
                       style: StrokeStyle(lineWidth: max(1.4, f * 0.009), dash: [f * 0.014, f * 0.010]))
            for side in [-1.0, 1.0] {
                ctx.fill(Path(ellipseIn: rect(f * 0.075, f * 0.075, dx: side * w / 2, dy: -h * 0.2)),
                         with: radial([(brassLight, 0), (brass, 0.6), (brassDark, 1)],
                                      CGPoint(x: side * w / 2 - f * 0.012, y: -h * 0.2 - f * 0.012), f * 0.05))
                ctx.fill(star(f * 0.022, at: CGPoint(x: side * w / 2, y: -h * 0.2)), with: .color(indigoDark))
            }
        case "capelet":
            shade(w: w * 0.94, h: h * 0.55, dy: h * 0.48, in: ctx)
            var cloth = Path()
            cloth.move(to: CGPoint(x: -w * 0.30, y: -h / 2))
            cloth.addQuadCurve(to: CGPoint(x: w * 0.30, y: -h / 2), control: CGPoint(x: 0, y: -h * 0.30))
            cloth.addCurve(to: CGPoint(x: w / 2, y: h * 0.28),
                           control1: CGPoint(x: w * 0.48, y: -h * 0.35), control2: CGPoint(x: w * 0.54, y: 0))
            for i in 0..<5 {
                let x1 = w * (0.5 - Double(i) * 0.2), x2 = w * (0.5 - Double(i + 1) * 0.2)
                cloth.addQuadCurve(to: CGPoint(x: x2, y: h * 0.28),
                                   control: CGPoint(x: (x1 + x2) / 2, y: h * 0.62))
            }
            cloth.addCurve(to: CGPoint(x: -w * 0.30, y: -h / 2),
                           control1: CGPoint(x: -w * 0.54, y: 0), control2: CGPoint(x: -w * 0.48, y: -h * 0.35))
            ctx.fill(cloth, with: matte(c(1, 0.97, 0.90), cream, creamDark, w: w, h: h))
            outline(cloth, creamDark, f, in: ctx)
            var opening = Path()
            opening.move(to: CGPoint(x: 0, y: -h * 0.34))
            opening.addLine(to: CGPoint(x: f * 0.035, y: h * 0.34))
            opening.addLine(to: CGPoint(x: -f * 0.035, y: h * 0.34))
            opening.closeSubpath()
            ctx.fill(opening, with: .color(creamDark.opacity(0.55)))
            // Collar
            var collar = Path()
            collar.move(to: CGPoint(x: -w * 0.32, y: -h * 0.46))
            collar.addQuadCurve(to: CGPoint(x: w * 0.32, y: -h * 0.46), control: CGPoint(x: 0, y: -h * 0.16))
            collar.addQuadCurve(to: CGPoint(x: -w * 0.32, y: -h * 0.46), control: CGPoint(x: 0, y: -h * 0.66))
            ctx.fill(collar, with: matte(cream, c(0.90, 0.82, 0.68), creamDark, w: w, h: h))
            outline(collar, creamDark, f, in: ctx)
            for y in [-0.08, 0.16] {
                ctx.fill(Path(ellipseIn: rect(f * 0.042, f * 0.042, dy: h * y)), with: .color(accent))
                ctx.fill(Path(ellipseIn: rect(f * 0.014, f * 0.014, dx: -f * 0.007, dy: h * y - f * 0.007)),
                         with: .color(.white.opacity(0.8)))
            }
        case "lantern":
            var c2 = ctx
            c2.rotate(by: .degrees(motion.animated ? sin(motion.t * 1.6) * 4 : 0))
            // Glow first, radial gradient, no blur.
            c2.fill(Path(ellipseIn: rect(w * 2.5, w * 2.5, dy: h * 0.10)), with: radial(
                [(c(1, 0.80, 0.42).opacity(0.42), 0), (c(1, 0.66, 0.28).opacity(0.16), 0.5), (.clear, 1)],
                CGPoint(x: 0, y: h * 0.10), w * 1.25))
            var handle = Path()
            handle.move(to: CGPoint(x: -w * 0.30, y: -h * 0.26))
            handle.addQuadCurve(to: CGPoint(x: w * 0.30, y: -h * 0.26), control: CGPoint(x: 0, y: -h * 0.78))
            c2.stroke(handle, with: .color(brassDark),
                      style: StrokeStyle(lineWidth: max(1.6, f * 0.011), lineCap: .round))
            // Cap, glass, flame, cage, base.
            var cap = Path()
            cap.move(to: CGPoint(x: -w * 0.46, y: -h * 0.18))
            cap.addQuadCurve(to: CGPoint(x: 0, y: -h * 0.38), control: CGPoint(x: -w * 0.30, y: -h * 0.36))
            cap.addQuadCurve(to: CGPoint(x: w * 0.46, y: -h * 0.18), control: CGPoint(x: w * 0.30, y: -h * 0.36))
            cap.closeSubpath()
            c2.fill(cap, with: matte(brassLight, brass, brassDark, w: w, h: h))
            outline(cap, brassDark, f, in: c2)
            let glass = Path(roundedRect: rect(w * 0.82, h * 0.52, dy: h * 0.10), cornerRadius: w * 0.20)
            c2.fill(glass, with: radial(
                [(c(1, 0.96, 0.78), 0), (c(1, 0.80, 0.42), 0.5), (c(0.92, 0.56, 0.20), 1)],
                CGPoint(x: 0, y: h * 0.10), w * 0.55))
            var flame = Path()
            flame.move(to: CGPoint(x: 0, y: -h * 0.06))
            flame.addCurve(to: CGPoint(x: w * 0.13, y: h * 0.22),
                           control1: CGPoint(x: w * 0.16, y: h * 0.04), control2: CGPoint(x: w * 0.16, y: h * 0.16))
            flame.addQuadCurve(to: CGPoint(x: -w * 0.13, y: h * 0.22), control: CGPoint(x: 0, y: h * 0.30))
            flame.addCurve(to: CGPoint(x: 0, y: -h * 0.06),
                           control1: CGPoint(x: -w * 0.16, y: h * 0.16), control2: CGPoint(x: -w * 0.10, y: h * 0.04))
            c2.fill(flame, with: .color(c(1, 0.62, 0.18)))
            c2.fill(Path(ellipseIn: rect(w * 0.13, h * 0.16, dy: h * 0.17)), with: .color(c(1, 0.92, 0.62)))
            c2.stroke(glass, with: .color(brassDark), lineWidth: max(1.6, f * 0.012))
            if detail {
                for x in [-0.27, 0.27] {
                    var bar = Path()
                    bar.move(to: CGPoint(x: w * x, y: -h * 0.16))
                    bar.addQuadCurve(to: CGPoint(x: w * x, y: h * 0.36),
                                     control: CGPoint(x: w * x * 1.35, y: h * 0.10))
                    c2.stroke(bar, with: .color(brassDark.opacity(0.85)), lineWidth: max(1.2, f * 0.008))
                }
            }
            let base = Path(roundedRect: rect(w * 0.92, h * 0.11, dy: h * 0.42), cornerRadius: f * 0.018)
            c2.fill(base, with: matte(brass, brass, brassDark, w: w, h: h))
            outline(base, brassDark, f, in: c2)
        case "boot":
            var boot = Path()
            boot.move(to: CGPoint(x: -w * 0.34, y: -h / 2))
            boot.addLine(to: CGPoint(x: w * 0.30, y: -h / 2))
            boot.addCurve(to: CGPoint(x: w / 2, y: h * 0.30),
                          control1: CGPoint(x: w * 0.34, y: -h * 0.05), control2: CGPoint(x: w * 0.52, y: h * 0.05))
            boot.addQuadCurve(to: CGPoint(x: -w * 0.42, y: h * 0.42), control: CGPoint(x: 0, y: h * 0.58))
            boot.addQuadCurve(to: CGPoint(x: -w * 0.34, y: -h / 2), control: CGPoint(x: -w * 0.48, y: 0))
            ctx.fill(boot, with: matte(leatherLight, leather, leatherDark, w: w, h: h))
            outline(boot, leatherDark, f, in: ctx)
            let cuff = Path(roundedRect: rect(w * 0.74, h * 0.34, dx: -w * 0.02, dy: -h * 0.42),
                            cornerRadius: f * 0.025)
            ctx.fill(cuff, with: matte(c(1, 0.97, 0.90), cream, creamDark, w: w, h: h))
            outline(cuff, creamDark, f, in: ctx)
            var sole = Path()
            sole.move(to: CGPoint(x: -w * 0.44, y: h * 0.40))
            sole.addQuadCurve(to: CGPoint(x: w / 2, y: h * 0.30), control: CGPoint(x: 0, y: h * 0.60))
            ctx.stroke(sole, with: .color(leatherDark),
                       style: StrokeStyle(lineWidth: max(2, f * 0.016), lineCap: .round))
            if detail {
                ctx.fill(Path(ellipseIn: rect(f * 0.035, f * 0.035, dx: w * 0.18, dy: h * 0.05)),
                         with: .color(brassLight))
            }
        case "auraBack", "auraFront":
            if ref == "auraFront", (!detail || !motion.animated && f < 90) { return }
            // Deterministic field: index + time only, no RNG, no Date().
            // Front motes are low and at the sides, excluded from the face disc.
            let back: [(Double, Double, Double)] = [
                (-0.74, -0.52, 1), (-0.58, -0.70, 0.8), (-0.30, -0.76, 0.7), (0.05, -0.80, 0.9),
                (0.38, -0.72, 0.75), (0.66, -0.58, 1), (0.80, -0.28, 0.8), (0.78, 0.08, 0.9),
                (-0.80, -0.14, 0.85), (-0.76, 0.22, 0.75), (0.70, 0.42, 0.8), (-0.66, 0.48, 0.7),
                (0.48, -0.80, 0.6), (-0.48, -0.62, 0.6)]
            let front: [(Double, Double, Double)] = [(-0.62, 0.34, 0.9), (0.64, 0.28, 1), (0.56, -0.44, 0.7)]
            var motes = ref == "auraBack" ? back : front
            if ref == "auraBack" {
                if motion.lowPower { motes = Array(motes.prefix(8)) }
                else if !motion.animated { motes = Array(motes.prefix(11)) }
            }
            for (i, mote) in motes.enumerated() {
                let phase = Double(i) * 1.71
                let driftX = motion.animated ? sin(motion.t * (0.5 + Double(i % 3) * 0.17) + phase) * 0.028 : 0
                let driftY = motion.animated ? cos(motion.t * 0.43 + phase) * 0.024 : 0
                let twinkle = motion.animated ? 0.55 + 0.40 * (0.5 + 0.5 * sin(motion.t * 1.3 + phase)) : 0.85
                let centre = CGPoint(x: (mote.0 + driftX) * f, y: (mote.1 + driftY) * f)
                let r = f * 0.030 * mote.2
                let warm = i.isMultiple(of: 3) ? c(0.85, 0.90, 1) : c(1, 0.82, 0.44)
                ctx.fill(Path(ellipseIn: rect(r * 4.4, r * 4.4, dx: Double(centre.x), dy: Double(centre.y))),
                         with: radial([(warm.opacity(0.55 * twinkle), 0), (.clear, 1)], centre, r * 2.2))
                ctx.fill(Path(ellipseIn: rect(r * 1.15, r * 1.15, dx: Double(centre.x), dy: Double(centre.y))),
                         with: .color(c(1, 0.94, 0.72).opacity(twinkle)))
                if detail, i.isMultiple(of: 3) {
                    ctx.fill(star(r * 2.0, at: centre), with: .color(warm.opacity(0.75 * twinkle)))
                }
            }
        default:
            break
        }
    }

    private static func knit(in ctx: GraphicsContext, w: Double, h: Double, f: Double, colour: Color) {
        // Small chevrons, clipped by the caller where it matters.
        let step = f * 0.045
        guard step > 2 else { return }
        var y = -h / 2 + step * 0.4
        var row = 0
        while y < h / 2 {
            var x = -w / 2 + (row.isMultiple(of: 2) ? 0 : step / 2)
            while x < w / 2 {
                var v = Path()
                v.move(to: CGPoint(x: x, y: y))
                v.addLine(to: CGPoint(x: x + step * 0.28, y: y + step * 0.34))
                v.addLine(to: CGPoint(x: x + step * 0.56, y: y))
                ctx.stroke(v, with: .color(colour), lineWidth: max(0.8, f * 0.005))
                x += step
            }
            y += step * 0.72; row += 1
        }
    }
}
