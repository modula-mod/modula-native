import SwiftUI

// The room itself, painted (2026-12-17; drawn richer 2026-12-18 --
// gradient walls, the window's light pooled on the floor, a far hill
// range behind the near one, and the second set of pieces; redrawn
// 2026-12-18 evening to the home backdrop's standard -- shaded
// surfaces everywhere, wood grain and fabric seams, bevelled frames,
// contact shadows and lamp glow, because flat fills read as
// clip-art next to the painted library on the home stage). One
// original vector scene: a small room seen from its open side, an
// arched window showing the real local light, a wall clock telling
// the real local time, and the furniture from MolibooRoomCatalogue.
// No image asset, no borrowed art, nothing traced from anywhere --
// every shape below is drawn from the item's own palette and motif,
// so the editor's thumbnails and the room can never disagree about
// what a piece is.
//
// The being is not painted here: the screen stands the resident's own
// DNA figure, in their real worn outfit, on the rug above this canvas.
//
// Proportions (Andrei, 2026-12-18): the scene is authored for one
// proportion and is never scaled non-uniformly. The full-bleed room
// used to pour the painting into the tall screen's frame, so the
// window, the shelf and the lamp all stretched vertically while the
// door card -- the same scene at its design aspect -- looked right.
// Both surfaces now fit the scene through MolibooRoomSceneLayout,
// and whatever canvas a tall screen leaves around the fitted rect
// is the room's own environment extended (the wall carried on
// above the fitted room, the floor carried on below it), never a
// stretched painting and never a foreign letterbox.

/// How the painted room meets a canvas of any shape: one design
/// aspect and one fitting, shared by the door card and the full
/// room so the two can never drift into different rooms again.
enum MolibooRoomSceneLayout {
    /// The scene's design proportion, width over height -- the
    /// aspect the World's door card renders it at (371 x 190 pt on
    /// the 440 pt phone the card was tuned on).
    static let designAspect: CGFloat = 1.42

    /// The height a scene of the given width stands at, for
    /// surfaces that size themselves to the scene (the door card).
    static func height(forWidth width: CGFloat) -> CGFloat {
        width / designAspect
    }

    /// The rect the scene is painted into inside `bounds`: as wide
    /// as the bounds allow at the design aspect (height-limited
    /// only when the bounds are too short for that), centred
    /// horizontally and anchored to the bottom, where the room's
    /// floor belongs. The floor rests on the bottom of whatever
    /// canvas holds the room -- on the room screen that is the
    /// catalogue panel's top edge, so the room stands on the panel
    /// and the canvas's slack gathers above it as wall; on the
    /// door card the canvas is exactly the fitted size, so the
    /// anchor makes no difference there. Width and height both
    /// come from the one aspect, so the scale is uniform by
    /// construction and nothing in the room can stretch.
    static func fittedRect(in bounds: CGRect) -> CGRect {
        guard bounds.width > 0, bounds.height > 0 else { return bounds }
        let aspect = bounds.width / bounds.height
        // Fill full-bleed room canvases cleanly edge-to-edge without an
        // awkward empty band above the ceiling; clamp only extreme aspects.
        if aspect >= 1.10 && aspect <= 1.75 {
            return bounds
        }
        let width = min(bounds.width, bounds.height * designAspect)
        let height = width / designAspect
        return CGRect(x: bounds.minX + (bounds.width - width) / 2,
                      y: bounds.maxY - height, width: width, height: height)
    }
}

struct MolibooRoomScene: View {
    let selection: MolibooRoomSelection
    let period: MolibooTimeOfDay
    let now: Date

    var body: some View {
        Canvas { ctx, size in
            MolibooRoomPaint.roomScene(&ctx, size: size, selection: selection,
                                       period: period, now: now)
        }
        .accessibilityHidden(true)
    }
}

/// One piece on its own, for the editor's grid: the same drawing the
/// room uses, at card size, never an icon standing in for it.
struct MolibooRoomItemArt: View {
    let item: MolibooRoomItem

    var body: some View {
        Canvas { ctx, size in
            let rect = CGRect(x: size.width * 0.08, y: size.height * 0.10,
                              width: size.width * 0.84, height: size.height * 0.80)
            switch item.category {
            case .wall:
                MolibooRoomPaint.wallSurface(&ctx, in: Path(roundedRect: rect, cornerRadius: 10),
                                             bounds: rect, item: item)
            case .floor:
                MolibooRoomPaint.floorSurface(&ctx, in: Path(roundedRect: rect, cornerRadius: 10),
                                              bounds: rect, item: item, perspective: false)
            case .rug:
                if item.motif == "none" {
                    MolibooRoomPaint.emptyPlace(&ctx, in: rect)
                } else {
                    MolibooRoomPaint.rug(&ctx, in: rect.insetBy(dx: 0, dy: rect.height * 0.18), item: item)
                }
            case .bed:
                MolibooRoomPaint.bed(&ctx, in: rect, item: item)
            case .seat:
                MolibooRoomPaint.seat(&ctx, in: rect, item: item)
            case .lamp:
                if item.motif == "none" {
                    MolibooRoomPaint.emptyPlace(&ctx, in: rect)
                } else {
                    MolibooRoomPaint.lamp(&ctx, in: rect, item: item, lit: true)
                }
            case .corner:
                MolibooRoomPaint.corner(&ctx, in: rect, item: item)
            case .plant:
                if item.motif == "none" {
                    MolibooRoomPaint.emptyPlace(&ctx, in: rect)
                } else {
                    MolibooRoomPaint.roomPlant(&ctx, in: rect, item: item)
                }
            case .art:
                MolibooRoomPaint.wallArt(&ctx, in: rect, item: item)
            case .decor:
                if item.motif == "none" {
                    MolibooRoomPaint.emptyPlace(&ctx, in: rect)
                } else {
                    MolibooRoomPaint.roomDecor(&ctx, in: rect, item: item, period: .evening)
                }
            }
        }
        .accessibilityHidden(true)
    }
}

enum MolibooRoomPaint {

    // MARK: Small tools

    private static func polygon(_ points: [CGPoint]) -> Path {
        var path = Path()
        guard let first = points.first else { return path }
        path.move(to: first)
        for point in points.dropFirst() { path.addLine(to: point) }
        path.closeSubpath()
        return path
    }

    private static func ellipse(cx: CGFloat, cy: CGFloat, w: CGFloat, h: CGFloat) -> Path {
        Path(ellipseIn: CGRect(x: cx - w / 2, y: cy - h / 2, width: w, height: h))
    }

    private static func shadow(_ ctx: inout GraphicsContext, cx: CGFloat, cy: CGFloat,
                               w: CGFloat, h: CGFloat) {
        ctx.fill(ellipse(cx: cx, cy: cy, w: w, h: h),
                 with: .color(Color.black.opacity(0.14)))
    }

    /// A soft contact shadow: three nested ellipses, darkest at the
    /// centre, so a piece settles onto the floor instead of hovering
    /// over a hard-edged blob. Cheap -- three fills, no blur pass.
    private static func softShadow(_ ctx: inout GraphicsContext, cx: CGFloat, cy: CGFloat,
                                   w: CGFloat, h: CGFloat, strength: Double = 0.16) {
        ctx.fill(ellipse(cx: cx, cy: cy, w: w, h: h),
                 with: .color(Color.black.opacity(strength * 0.35)))
        ctx.fill(ellipse(cx: cx, cy: cy, w: w * 0.78, h: h * 0.78),
                 with: .color(Color.black.opacity(strength * 0.6)))
        ctx.fill(ellipse(cx: cx, cy: cy, w: w * 0.52, h: h * 0.52),
                 with: .color(Color.black.opacity(strength)))
    }

    /// A vertical light fall: `top` at the rect's top edge shading
    /// to `bottom` at its foot. The workhorse for fabric, wood and
    /// painted metal -- one gradient instead of a flat fill.
    private static func vShade(_ ctx: inout GraphicsContext, _ path: Path,
                               in rect: CGRect, top: Color, bottom: Color) {
        ctx.fill(path, with: .linearGradient(
            Gradient(colors: [top, bottom]),
            startPoint: CGPoint(x: rect.midX, y: rect.minY),
            endPoint: CGPoint(x: rect.midX, y: rect.maxY)))
    }

    /// A warm halo around a lit thing, drawn before the thing
    /// itself: bright at the centre, gone at the rim.
    private static func glow(_ ctx: inout GraphicsContext, cx: CGFloat, cy: CGFloat,
                             w: CGFloat, h: CGFloat, colour: Color, strength: Double) {
        ctx.fill(ellipse(cx: cx, cy: cy, w: w, h: h),
                 with: .radialGradient(
                    Gradient(colors: [colour.opacity(strength), colour.opacity(0)]),
                    center: CGPoint(x: cx, y: cy), startRadius: 0,
                    endRadius: w / 2))
    }

    /// A pointed leaf along the stem direction, for the plants:
    /// two quad curves meeting at the tip, never an ellipse.
    private static func leafPath(cx: CGFloat, cy: CGFloat, length: CGFloat,
                                 width: CGFloat, dx: CGFloat, dy: CGFloat) -> Path {
        let len = max(0.001, hypot(dx, dy))
        let ux = dx / len, uy = dy / len
        let px = -uy, py = ux
        let tip = CGPoint(x: cx + ux * length, y: cy + uy * length)
        var path = Path()
        path.move(to: CGPoint(x: cx, y: cy))
        path.addQuadCurve(to: tip,
                          control: CGPoint(x: cx + ux * length * 0.5 + px * width,
                                           y: cy + uy * length * 0.5 + py * width))
        path.addQuadCurve(to: CGPoint(x: cx, y: cy),
                          control: CGPoint(x: cx + ux * length * 0.5 - px * width,
                                           y: cy + uy * length * 0.5 - py * width))
        path.closeSubpath()
        return path
    }

    private static func star(cx: CGFloat, cy: CGFloat, r: CGFloat) -> Path {
        var path = Path()
        for i in 0..<8 {
            let angle = CGFloat(i) * .pi / 4 - .pi / 2
            let radius = i.isMultiple(of: 2) ? r : r * 0.42
            let point = CGPoint(x: cx + cos(angle) * radius, y: cy + sin(angle) * radius)
            if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        path.closeSubpath()
        return path
    }

    /// An honest empty place for "no rug" / "no lamp": a dashed
    /// outline of where the piece would stand, not a greyed product.
    static func emptyPlace(_ ctx: inout GraphicsContext, in rect: CGRect) {
        let path = Path(roundedRect: rect.insetBy(dx: rect.width * 0.12, dy: rect.height * 0.12),
                        cornerRadius: 12)
        ctx.stroke(path, with: .color(Color.secondary.opacity(0.55)),
                   style: StrokeStyle(lineWidth: 1.6, dash: [5, 5]))
    }

    // MARK: The room on a canvas of any shape

    /// Paints a whole canvas: the room's own environment first,
    /// extended past the design frame in the room's own tones, then
    /// the designed room itself inside its fitted rect.
    static func roomScene(_ ctx: inout GraphicsContext, size: CGSize,
                          selection: MolibooRoomSelection,
                          period: MolibooTimeOfDay, now: Date) {
        let bounds = CGRect(origin: .zero, size: size)
        let frame = MolibooRoomSceneLayout.fittedRect(in: bounds)
        backdrop(&ctx, bounds: bounds, frame: frame,
                 selection: selection, period: period)
        room(&ctx, in: frame, selection: selection, period: period, now: now,
             hasTopContinuation: frame.minY > bounds.minY + 1)
    }

    /// The evening/night dim, one colour wherever it falls -- over
    /// the designed room and over its extension alike.
    static func nightDim(_ period: MolibooTimeOfDay) -> Color {
        Color(red: 0.08, green: 0.10, blue: 0.28)
            .opacity(period == .night ? 0.26 : 0.14)
    }

    /// Everything outside the design frame, in the room's own
    /// palette: a wash running from the wall's tones into the
    /// floor's over the whole canvas, the wall itself carried on
    /// above the frame and the floor itself carried on below it,
    /// and the hour's dim over all of it. A tall screen shows more
    /// room, never a stretched one, and the slack is never a
    /// foreign colour.
    private static func backdrop(_ ctx: inout GraphicsContext, bounds: CGRect,
                                 frame: CGRect, selection: MolibooRoomSelection,
                                 period: MolibooTimeOfDay) {
        let wall = selection.item(.wall)
        let floor = selection.item(.floor)
        ctx.fill(Path(bounds), with: .linearGradient(
            Gradient(colors: [wall.primary, wall.secondary.opacity(0.72),
                              floor.primary]),
            startPoint: CGPoint(x: bounds.midX, y: bounds.minY),
            endPoint: CGPoint(x: bounds.midX, y: bounds.maxY)))
        if frame.minY > bounds.minY {
            wallContinuation(&ctx, in: CGRect(x: bounds.minX, y: bounds.minY,
                                              width: bounds.width,
                                              height: frame.minY - bounds.minY),
                             item: wall)
        }
        if frame.maxY < bounds.maxY {
            floorContinuation(&ctx, in: CGRect(x: bounds.minX, y: frame.maxY,
                                               width: bounds.width,
                                               height: bounds.maxY - frame.maxY),
                              item: floor)
        }
        if period.isDark {
            // The extension dims with the room. The designed room
            // paints over this inside its own frame and dims itself
            // there, so every part of the canvas is dimmed once.
            ctx.fill(Path(bounds), with: .color(nightDim(period)))
        }
    }

    /// The wall carried on above the design frame: the wall's own
    /// gradient, lit at the top and deepening towards the fitted
    /// room's ceiling line, in the same tones the back wall itself
    /// is painted with, so the eye reads one tall wall, not a
    /// painting hung on a slab.
    private static func wallContinuation(_ ctx: inout GraphicsContext,
                                         in rect: CGRect,
                                         item: MolibooRoomItem) {
        let w = rect.width
        let h = rect.height
        // Side walls continue straight up behind the top chrome so there is
        // never a horizontal seam between the upper wall and the room frame.
        let leftRect = CGRect(x: rect.minX, y: rect.minY, width: w * 0.14, height: h + 2)
        let rightRect = CGRect(x: rect.minX + w * 0.86, y: rect.minY, width: w * 0.14, height: h + 2)
        let backRect = CGRect(x: rect.minX + w * 0.14, y: rect.minY, width: w * 0.72, height: h + 2)

        ctx.fill(Path(leftRect), with: .linearGradient(
            Gradient(colors: [item.secondary.opacity(0.62), item.secondary.opacity(0.88)]),
            startPoint: CGPoint(x: leftRect.minX, y: leftRect.midY),
            endPoint: CGPoint(x: leftRect.maxX, y: leftRect.midY)))
        ctx.fill(Path(rightRect), with: .linearGradient(
            Gradient(colors: [item.secondary.opacity(0.86), item.secondary.opacity(0.58)]),
            startPoint: CGPoint(x: rightRect.minX, y: rightRect.midY),
            endPoint: CGPoint(x: rightRect.maxX, y: rightRect.midY)))

        // Back wall wallpaper continues seamlessly up behind status bar & nav pill
        wallSurface(&ctx, in: Path(backRect), bounds: backRect, item: item)

        // Corner ambient occlusion matching the room back wall below
        ctx.fill(Path(backRect), with: .linearGradient(
            Gradient(stops: [
                .init(color: Color.black.opacity(0.18), location: 0.0),
                .init(color: .clear, location: 0.14),
                .init(color: .clear, location: 0.86),
                .init(color: Color.black.opacity(0.20), location: 1.0),
            ]),
            startPoint: CGPoint(x: backRect.minX, y: backRect.midY),
            endPoint: CGPoint(x: backRect.maxX, y: backRect.midY)))

        // Soft ceiling ambient occlusion at the very top edge
        ctx.fill(Path(rect), with: .linearGradient(
            Gradient(stops: [
                .init(color: Color.black.opacity(0.26), location: 0.0),
                .init(color: Color.black.opacity(0.08), location: 0.35),
                .init(color: .clear, location: 0.75),
            ]),
            startPoint: CGPoint(x: rect.midX, y: rect.minY),
            endPoint: CGPoint(x: rect.midX, y: rect.maxY)))

        // Refined architectural picture-rail trim at the join between the
        // upper frieze and the room back wall so the transition reads as craft.
        let railH: CGFloat = 5
        let railRect = CGRect(x: backRect.minX, y: rect.maxY - railH, width: backRect.width, height: railH)
        ctx.fill(Path(railRect), with: .linearGradient(
            Gradient(colors: [Color.white.opacity(0.45), item.secondary.opacity(0.40)]),
            startPoint: CGPoint(x: railRect.midX, y: railRect.minY),
            endPoint: CGPoint(x: railRect.midX, y: railRect.maxY)))
        ctx.fill(Path(CGRect(x: backRect.minX, y: rect.maxY, width: backRect.width, height: 2)),
                 with: .color(Color.black.opacity(0.08)))

        // Continuous corner creases from the very top edge down into the room
        for cx in [rect.minX + w * 0.14, rect.minX + w * 0.86] {
            var crease = Path()
            crease.move(to: CGPoint(x: cx, y: rect.minY))
            crease.addLine(to: CGPoint(x: cx, y: rect.maxY + 2))
            ctx.stroke(crease, with: .color(Color.black.opacity(0.22)), lineWidth: 2.2)
        }
    }

    /// The floor carried on below the design frame: the floor's own
    /// tones deepening a little as they come towards the viewer,
    /// and -- for the boarded and tiled floors -- the seams running
    /// on at the same places they reach the frame's bottom edge, so
    /// the eye reads one floor, not a painting and a slab.
    private static func floorContinuation(_ ctx: inout GraphicsContext,
                                          in rect: CGRect,
                                          item: MolibooRoomItem) {
        ctx.fill(Path(rect), with: .linearGradient(
            Gradient(colors: [item.primary, item.secondary.opacity(0.85)]),
            startPoint: CGPoint(x: rect.midX, y: rect.minY),
            endPoint: CGPoint(x: rect.midX, y: rect.maxY)))
        if item.motif == "boards" || item.motif == "tiles" {
            let cols = 9
            for col in 0...cols {
                let x = rect.minX + rect.width * CGFloat(col) / CGFloat(cols)
                var seam = Path()
                seam.move(to: CGPoint(x: x, y: rect.minY))
                seam.addLine(to: CGPoint(x: x, y: rect.maxY))
                ctx.stroke(seam, with: .color(item.accent.opacity(0.55)),
                           lineWidth: 1.6)
            }
        }
    }

    // MARK: The room

    /// The designed room, painted into `rect` and nowhere else. The
    /// caller has fitted the rect to the design aspect, so every
    /// fraction below lands exactly as it does on the door card.
    static func room(_ ctx: inout GraphicsContext, in rect: CGRect,
                     selection: MolibooRoomSelection,
                     period: MolibooTimeOfDay, now: Date,
                     hasTopContinuation: Bool = false) {
        ctx.translateBy(x: rect.minX, y: rect.minY)
        ctx.clip(to: Path(CGRect(origin: .zero, size: rect.size)))
        let size = rect.size
        let w = size.width
        let h = size.height
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: w * x, y: h * y) }
        let wall = selection.item(.wall)

        // Side walls and ceiling first, in the wall's deeper tone, so
        // the back wall reads as the lit one. Each is a gradient, not
        // a flat fill: the side walls darken towards the room's open
        // edge, the way light falls off, and the ceiling stays pale.
        let topY: CGFloat = hasTopContinuation ? 0.0 : 0.05
        let leftWall = polygon([p(0, 0), p(0.14, topY), p(0.14, 0.60), p(0, 1)])
        let rightWall = polygon([p(1, 0), p(0.86, topY), p(0.86, 0.60), p(1, 1)])
        ctx.fill(leftWall, with: .linearGradient(
            Gradient(colors: [wall.secondary.opacity(0.62), wall.secondary.opacity(0.88)]),
            startPoint: p(0, 0.3), endPoint: p(0.14, 0.3)))
        ctx.fill(rightWall, with: .linearGradient(
            Gradient(colors: [wall.secondary.opacity(0.86), wall.secondary.opacity(0.58)]),
            startPoint: p(0.86, 0.3), endPoint: p(1, 0.3)))
        if !hasTopContinuation {
            ctx.fill(polygon([p(0, 0), p(1, 0), p(0.86, 0.05), p(0.14, 0.05)]),
                     with: .linearGradient(
                        Gradient(colors: [Color.white, wall.primary.opacity(0.55)]),
                        startPoint: p(0.5, 0), endPoint: p(0.5, 0.05)))
        }

        let back = CGRect(x: w * 0.14, y: h * topY, width: w * 0.72, height: h * (0.60 - topY))
        wallSurface(&ctx, in: Path(back), bounds: back, item: wall)

        // Storybook interior depth: soft ambient occlusion in wall corners,
        // warm upper bounce from the ceiling, and delicate lower wainscoting shadow.
        ctx.fill(Path(back), with: .linearGradient(
            Gradient(stops: [
                .init(color: Color.black.opacity(0.18), location: 0.0),
                .init(color: .clear, location: 0.14),
                .init(color: .clear, location: 0.86),
                .init(color: Color.black.opacity(0.20), location: 1.0),
            ]),
            startPoint: p(0.14, 0.30), endPoint: p(0.86, 0.30)))
        ctx.fill(Path(back), with: .linearGradient(
            Gradient(stops: [
                .init(color: Color.black.opacity(0.14), location: 0.0),
                .init(color: Color(red: 1.0, green: 0.96, blue: 0.88).opacity(period.isDark ? 0.04 : 0.14), location: 0.35),
                .init(color: .clear, location: 0.72),
                .init(color: Color.black.opacity(0.16), location: 1.0),
            ]),
            startPoint: p(0.50, 0.05), endPoint: p(0.50, 0.60)))
        // Subtle chair-rail / wainscoting trim across the back wall
        let railY = h * 0.44
        ctx.fill(Path(CGRect(x: w * 0.14, y: railY, width: w * 0.72, height: h * 0.010)),
                 with: .linearGradient(
                    Gradient(colors: [Color.white.opacity(0.32), Color.black.opacity(0.08)]),
                    startPoint: CGPoint(x: w * 0.5, y: railY),
                    endPoint: CGPoint(x: w * 0.5, y: railY + h * 0.010)))
        ctx.fill(Path(CGRect(x: w * 0.14, y: railY + h * 0.010, width: w * 0.72, height: h * 0.15)),
                 with: .linearGradient(
                    Gradient(colors: [Color.black.opacity(0.07), Color.black.opacity(0.14)]),
                    startPoint: CGPoint(x: w * 0.5, y: railY + h * 0.010),
                    endPoint: CGPoint(x: w * 0.5, y: h * 0.60)))
        for creaseX in [0.14, 0.86] {
            var crease = Path()
            crease.move(to: p(creaseX, topY))
            crease.addLine(to: p(creaseX, 0.60))
            ctx.stroke(crease, with: .color(Color.black.opacity(0.22)), lineWidth: 2.2)
        }

        // Architectural crown molding along the ceiling-to-wall joint (only when
        // ceiling is inside this frame; otherwise the upper continuation owns it)
        if !hasTopContinuation {
            let crown = CGRect(x: back.minX, y: back.minY, width: back.width, height: h * 0.014)
            ctx.fill(Path(crown), with: .linearGradient(
                Gradient(colors: [Color.white.opacity(0.65), wall.secondary.opacity(0.35)]),
                startPoint: CGPoint(x: back.midX, y: crown.minY),
                endPoint: CGPoint(x: back.midX, y: crown.maxY)))
            ctx.fill(Path(CGRect(x: back.minX, y: crown.maxY, width: back.width, height: h * 0.006)),
                     with: .color(Color.black.opacity(0.09)))
        }

        // Subtle dado rail / wainscoting molding across the lower wall
        let dadoY = back.minY + back.height * 0.68
        ctx.fill(Path(CGRect(x: back.minX, y: dadoY, width: back.width, height: back.maxY - dadoY)),
                 with: .color(Color.black.opacity(0.045)))
        ctx.fill(Path(CGRect(x: back.minX, y: dadoY - h * 0.005, width: back.width, height: h * 0.008)),
                 with: .linearGradient(
                    Gradient(colors: [Color.white.opacity(0.55), wall.secondary.opacity(0.45)]),
                    startPoint: CGPoint(x: back.midX, y: dadoY - h * 0.005),
                    endPoint: CGPoint(x: back.midX, y: dadoY + h * 0.003)))
        ctx.fill(Path(CGRect(x: back.minX, y: dadoY + h * 0.003, width: back.width, height: h * 0.005)),
                 with: .color(Color.black.opacity(0.07)))

        // Corner ambient occlusion gradients where side walls meet the back wall
        ctx.fill(Path(CGRect(x: back.minX, y: back.minY, width: w * 0.06, height: back.height)),
                 with: .linearGradient(
                    Gradient(colors: [Color.black.opacity(0.14), .clear]),
                    startPoint: CGPoint(x: back.minX, y: back.midY),
                    endPoint: CGPoint(x: back.minX + w * 0.06, y: back.midY)))
        ctx.fill(Path(CGRect(x: back.maxX - w * 0.06, y: back.minY, width: w * 0.06, height: back.height)),
                 with: .linearGradient(
                    Gradient(colors: [.clear, Color.black.opacity(0.14)]),
                    startPoint: CGPoint(x: back.maxX - w * 0.06, y: back.midY),
                    endPoint: CGPoint(x: back.maxX, y: back.midY)))
        // Skirting where wall meets floor: a shadow line where the
        // wall's foot falls back, then the board itself, lit at its
        // top edge and quiet at its foot -- a strip of joinery, not
        // a white stripe.
        ctx.fill(Path(CGRect(x: back.minX, y: back.maxY - h * 0.026,
                             width: back.width, height: h * 0.006)),
                 with: .color(Color.black.opacity(0.10)))
        let skirting = CGRect(x: back.minX, y: back.maxY - h * 0.020,
                              width: back.width, height: h * 0.020)
        vShade(&ctx, Path(skirting), in: skirting,
               top: Color.white.opacity(0.95), bottom: wall.secondary.opacity(0.55))
        ctx.fill(Path(CGRect(x: back.minX, y: back.maxY - h * 0.020,
                             width: back.width, height: h * 0.003)),
                 with: .color(Color.white.opacity(0.9)))
        // Recessed wainscoting panels along the lower back wall
        let panelCount = 6
        let panelGap = back.width * 0.022
        let panelW = (back.width - panelGap * CGFloat(panelCount + 1)) / CGFloat(panelCount)
        let panelY = dadoY + h * 0.016
        let panelH = max(4, (back.maxY - h * 0.032) - panelY)
        for i in 0..<panelCount {
            let pr = CGRect(x: back.minX + panelGap + CGFloat(i) * (panelW + panelGap),
                            y: panelY, width: panelW, height: panelH)
            ctx.stroke(Path(roundedRect: pr, cornerRadius: 2),
                       with: .color(Color.black.opacity(0.08)), lineWidth: 1)
            ctx.stroke(Path(roundedRect: pr.insetBy(dx: 1.5, dy: 1.5), cornerRadius: 1.5),
                       with: .color(Color.white.opacity(0.18)), lineWidth: 0.8)
        }
        // Perspective baseboards along the left & right side walls
        let leftSkirt = polygon([p(0.14, 0.580), p(0.14, 0.600), p(0, 1.0), p(0, 0.962)])
        let rightSkirt = polygon([p(0.86, 0.580), p(0.86, 0.600), p(1, 1.0), p(1, 0.962)])
        ctx.fill(leftSkirt, with: .linearGradient(
            Gradient(colors: [Color.white.opacity(0.68), wall.secondary.opacity(0.55)]),
            startPoint: p(0.14, 0.59), endPoint: p(0, 0.98)))
        ctx.fill(rightSkirt, with: .linearGradient(
            Gradient(colors: [Color.white.opacity(0.68), wall.secondary.opacity(0.55)]),
            startPoint: p(0.86, 0.59), endPoint: p(1, 0.98)))

        let floorPath = polygon([p(0.14, 0.60), p(0.86, 0.60), p(1, 1), p(0, 1)])
        floorSurface(&ctx, in: floorPath,
                     bounds: CGRect(x: 0, y: h * 0.60, width: w, height: h * 0.40),
                     item: selection.item(.floor), perspective: true)
        ctx.drawLayer { layer in
            layer.clip(to: floorPath)
            layer.fill(Path(CGRect(x: 0, y: h * 0.60, width: w, height: h * 0.05)),
                       with: .linearGradient(
                        Gradient(colors: [Color.black.opacity(0.10), Color.black.opacity(0)]),
                        startPoint: p(0.5, 0.60), endPoint: p(0.5, 0.65)))
            // Daylight from the window, pooled on the boards: a soft
            // bright patch under the window, gone once the day is.
            layer.fill(ellipse(cx: w * 0.50, cy: h * 0.84, w: w * 0.52, h: h * 0.17),
                       with: .radialGradient(
                        Gradient(colors: [Color.white.opacity(period.isDark ? 0.03 : 0.13),
                                          Color.white.opacity(0)]),
                        center: p(0.50, 0.84), startRadius: 0, endRadius: w * 0.26))
            // And the shaft that carries it there: a widening wedge
            // of light from the sill to the pool, brightest where it
            // leaves the glass. Day only -- at night the lamp answers
            // instead, further down.
            // Volumetric window light shaft onto the wood floor — golden
            // sunlight by day, soft silvery-blue moonlight at night.
            let shaft = polygon([p(0.405, 0.60), p(0.595, 0.60),
                                 p(0.76, 0.98), p(0.24, 0.98)])
            let beamColor = period.isDark
                ? Color(red: 0.70, green: 0.82, blue: 1.0)
                : Color(red: 1.0, green: 0.95, blue: 0.78)
            layer.fill(shaft, with: .linearGradient(
                Gradient(colors: [beamColor.opacity(period.isDark ? 0.14 : 0.18),
                                  beamColor.opacity(0.0)]),
                startPoint: p(0.5, 0.60), endPoint: p(0.5, 0.98)))
        }

        // The window's light on the wall around it, laid down before
        // the frame so the frame sits in its own glow.
        ctx.fill(ellipse(cx: w * 0.50, cy: h * 0.27, w: w * 0.44, h: h * 0.52),
                 with: .radialGradient(
                    Gradient(colors: [Color(red: 1, green: 0.94, blue: 0.78)
                                        .opacity(period.isDark ? 0.05 : 0.16),
                                      Color(red: 1, green: 0.94, blue: 0.78).opacity(0)]),
                    center: p(0.50, 0.27), startRadius: 0, endRadius: w * 0.22))
        window(&ctx, in: CGRect(x: w * 0.395, y: h * 0.095, width: w * 0.21, height: h * 0.36),
               period: period, now: now, wall: wall)
        drawCozyCurtains(&ctx, windowRect: CGRect(x: w * 0.395, y: h * 0.095, width: w * 0.21, height: h * 0.36),
                         period: period, wall: wall)
        clock(&ctx, centre: p(0.685, 0.165), radius: w * 0.040, now: now)
        // Customizable wall art beside the clock
        wallArt(&ctx, in: CGRect(x: w * 0.742, y: h * 0.100, width: w * 0.100, height: h * 0.120),
                item: selection.item(.art))

        // A soft shadow where the corner piece meets the floor, so
        // it stands in the room rather than floating on it.
        softShadow(&ctx, cx: w * 0.24, cy: h * 0.618, w: w * 0.18, h: h * 0.038, strength: 0.20)
        corner(&ctx, in: CGRect(x: w * 0.165, y: h * 0.24, width: w * 0.15, height: h * 0.37),
               item: selection.item(.corner))

        // Customizable room plant (hanging ivy drapes from upper left; potted
        // plants stand grounded between the corner piece and the window)
        let plantItem = selection.item(.plant)
        if plantItem.motif != "none" {
            if plantItem.motif == "ivy" {
                roomPlant(&ctx, in: CGRect(x: w * 0.295, y: h * 0.04, width: w * 0.095, height: h * 0.25),
                          item: plantItem)
            } else {
                softShadow(&ctx, cx: w * 0.352, cy: h * 0.635, w: w * 0.10, h: h * 0.026, strength: 0.18)
                roomPlant(&ctx, in: CGRect(x: w * 0.305, y: h * 0.445, width: w * 0.095, height: h * 0.195),
                          item: plantItem)
            }
        }

        let rugItem = selection.item(.rug)
        if rugItem.motif != "none" {
            softShadow(&ctx, cx: w * 0.50, cy: h * 0.865, w: w * 0.52, h: h * 0.22,
                       strength: 0.14)
            rug(&ctx, in: CGRect(x: w * 0.26, y: h * 0.76, width: w * 0.48, height: h * 0.20),
                item: rugItem)
        }

        let lampItem = selection.item(.lamp)
        let lit = MolibooRoomLight.lampLit(period: period, lamp: lampItem)
        if lampItem.motif != "none" {
            if lampItem.motif == "fairy" {
                lamp(&ctx, in: CGRect(x: w * 0.14, y: h * 0.04, width: w * 0.72, height: h * 0.14),
                     item: lampItem, lit: lit)
            } else {
                softShadow(&ctx, cx: w * 0.82, cy: h * 0.718, w: w * 0.12, h: h * 0.03, strength: 0.18)
                lamp(&ctx, in: CGRect(x: w * 0.755, y: h * 0.30, width: w * 0.13, height: h * 0.42),
                     item: lampItem, lit: lit)
            }
        }

        // Grounded contact shadows drawn underneath bed & seat so they never float
        softShadow(&ctx, cx: w * 0.195, cy: h * 0.892, w: w * 0.35, h: h * 0.062, strength: 0.22)
        bed(&ctx, in: CGRect(x: w * 0.025, y: h * 0.64, width: w * 0.345, height: h * 0.26),
            item: selection.item(.bed))

        softShadow(&ctx, cx: w * 0.815, cy: h * 0.896, w: w * 0.33, h: h * 0.058, strength: 0.22)
        seat(&ctx, in: CGRect(x: w * 0.65, y: h * 0.645, width: w * 0.325, height: h * 0.255),
             item: selection.item(.seat))

        // Customizable foreground decor piece beside the rug
        let decorItem = selection.item(.decor)
        if decorItem.motif != "none" {
            softShadow(&ctx, cx: w * 0.625, cy: h * 0.898, w: w * 0.13, h: h * 0.032, strength: 0.20)
            roomDecor(&ctx, in: CGRect(x: w * 0.562, y: h * 0.775, width: w * 0.125, height: h * 0.125),
                      item: decorItem, period: period)
        }

        // The hour, over everything: evening and night dim the room
        // the way the window already says they should, and a lit lamp
        // answers with its own warm pool. Day adds nothing.


        if period.isDark {
            ctx.fill(Path(CGRect(origin: .zero, size: size)),
                     with: .color(nightDim(period)))
            // Soft moonlight spill around the arched window
            let winCentre = p(0.50, 0.28)
            ctx.fill(ellipse(cx: winCentre.x, cy: winCentre.y, w: w * 0.50, h: h * 0.48),
                     with: .radialGradient(
                        Gradient(colors: [Color(red: 0.68, green: 0.80, blue: 1.0).opacity(0.14),
                                          Color(red: 0.68, green: 0.80, blue: 1.0).opacity(0)]),
                        center: winCentre, startRadius: 0, endRadius: w * 0.26))
            if lit {
                // Multi-layered warm tungsten lamp halo illuminating wall, sofa & floor
                let centre = p(0.82, 0.38)
                ctx.fill(ellipse(cx: centre.x, cy: centre.y, w: w * 0.86, h: h * 0.86),
                         with: .radialGradient(
                            Gradient(stops: [
                                .init(color: Color(red: 1.0, green: 0.86, blue: 0.54).opacity(0.52), location: 0.0),
                                .init(color: Color(red: 1.0, green: 0.76, blue: 0.38).opacity(0.24), location: 0.42),
                                .init(color: Color(red: 1.0, green: 0.72, blue: 0.34).opacity(0.0), location: 1.0),
                            ]),
                            center: centre, startRadius: 0, endRadius: w * 0.44))
            }
        }
        if lit {
            ctx.fill(ellipse(cx: w * 0.72, cy: h * 0.80, w: w * 0.62, h: h * 0.30),
                     with: .radialGradient(
                        Gradient(stops: [
                            .init(color: Color(red: 1.0, green: 0.85, blue: 0.52).opacity(period.isDark ? 0.28 : 0.12), location: 0.0),
                            .init(color: Color(red: 1.0, green: 0.78, blue: 0.42).opacity(0.0), location: 1.0),
                        ]),
                        center: p(0.72, 0.80), startRadius: 0, endRadius: w * 0.32))
        }
        ctx.fill(ellipse(cx: w * 0.50, cy: h * 0.76, w: w * 0.46, h: h * 0.18),
                 with: .radialGradient(
                    Gradient(colors: [
                        (period.isDark ? Color(red: 0.72, green: 0.84, blue: 1.0) : Color(red: 1.0, green: 0.96, blue: 0.84))
                            .opacity(period.isDark ? 0.12 : 0.22),
                        .clear
                    ]),
                    center: p(0.50, 0.76), startRadius: 0, endRadius: w * 0.24))
        // Subtle framing vignette to add depth & focus onto the Moliboo on the rug
        ctx.fill(Path(CGRect(origin: .zero, size: size)),
                 with: .radialGradient(
                    Gradient(stops: [
                        .init(color: .clear, location: 0.52),
                        .init(color: Color.black.opacity(0.22), location: 1.0),
                    ]),
                    center: p(0.50, 0.56), startRadius: w * 0.20, endRadius: max(w, h) * 0.76))
    }

    // MARK: Surfaces

    static func wallSurface(_ ctx: inout GraphicsContext, in path: Path,
                            bounds: CGRect, item: MolibooRoomItem) {
        ctx.drawLayer { layer in
            layer.clip(to: path)
            layer.fill(Path(bounds),
                       with: .linearGradient(
                        Gradient(colors: [item.primary, item.secondary.opacity(0.72)]),
                        startPoint: CGPoint(x: bounds.midX, y: bounds.minY),
                        endPoint: CGPoint(x: bounds.midX, y: bounds.maxY)))
            // The light the wall actually lives in: a gentle lift
            // across its upper half, as if the window's light reaches
            // it, and a settling shade at its foot behind the
            // furniture. Flat wallpaper becomes a lit wall.
            layer.fill(Path(bounds),
                       with: .linearGradient(
                        Gradient(colors: [Color.white.opacity(0.10),
                                          Color.white.opacity(0),
                                          Color.black.opacity(0.07)]),
                        startPoint: CGPoint(x: bounds.midX, y: bounds.minY),
                        endPoint: CGPoint(x: bounds.midX, y: bounds.maxY)))
            layer.fill(ellipse(cx: bounds.midX, cy: bounds.minY + bounds.height * 0.18,
                               w: bounds.width * 0.9, h: bounds.height * 0.7),
                       with: .radialGradient(
                        Gradient(colors: [Color.white.opacity(0.07), Color.white.opacity(0)]),
                        center: CGPoint(x: bounds.midX, y: bounds.minY + bounds.height * 0.18),
                        startRadius: 0, endRadius: bounds.width * 0.45))
            switch item.motif {
            case "arches":
                let step = bounds.width / 5
                for i in 0..<5 {
                    let x = bounds.minX + step * CGFloat(i) + step * 0.16
                    var arch = Path()
                    let aw = step * 0.68
                    let top = bounds.minY + bounds.height * 0.16
                    arch.move(to: CGPoint(x: x, y: bounds.maxY))
                    arch.addLine(to: CGPoint(x: x, y: top + aw / 2))
                    arch.addArc(center: CGPoint(x: x + aw / 2, y: top + aw / 2),
                                radius: aw / 2, startAngle: .degrees(180),
                                endAngle: .degrees(0), clockwise: false)
                    arch.addLine(to: CGPoint(x: x + aw, y: bounds.maxY))
                    arch.closeSubpath()
                    layer.fill(arch, with: .color(item.accent.opacity(0.13)))
                    // The arch is a shallow recess: shade pooled at
                    // its foot, and a hair of light along its curve
                    // where the plaster turns towards the room.
                    layer.drawLayer { inner in
                        inner.clip(to: arch)
                        inner.fill(Path(CGRect(x: x, y: bounds.maxY - bounds.height * 0.22,
                                               width: aw, height: bounds.height * 0.22)),
                                   with: .linearGradient(
                                    Gradient(colors: [Color.black.opacity(0),
                                                      Color.black.opacity(0.06)]),
                                    startPoint: CGPoint(x: x, y: bounds.maxY - bounds.height * 0.22),
                                    endPoint: CGPoint(x: x, y: bounds.maxY)))
                    }
                    var rim = Path()
                    rim.move(to: CGPoint(x: x, y: top + aw / 2 + 6))
                    rim.addArc(center: CGPoint(x: x + aw / 2, y: top + aw / 2),
                               radius: aw / 2, startAngle: .degrees(180),
                               endAngle: .degrees(0), clockwise: false)
                    layer.stroke(rim, with: .color(Color.white.opacity(0.20)), lineWidth: 1.4)
                }
            case "dots":
                let stepX = bounds.width / 9
                let stepY = bounds.height / 6
                for row in 0..<6 {
                    for col in 0..<9 {
                        let x = bounds.minX + stepX * (CGFloat(col) + (row.isMultiple(of: 2) ? 0.5 : 0.95))
                        let y = bounds.minY + stepY * (CGFloat(row) + 0.5)
                        // A dew dot with its own tiny shadow, so the
                        // dots sit on the wall instead of in it.
                        layer.fill(ellipse(cx: x, cy: y + 1.2, w: 5, h: 5),
                                   with: .color(Color.black.opacity(0.08)))
                        layer.fill(ellipse(cx: x, cy: y, w: 5, h: 5),
                                   with: .color(Color.white.opacity(0.5)))
                        layer.fill(ellipse(cx: x - 1, cy: y - 1, w: 2, h: 2),
                                   with: .color(Color.white.opacity(0.65)))
                    }
                }
            case "stars":
                let stepX = bounds.width / 7
                let stepY = bounds.height / 5
                for row in 0..<5 {
                    for col in 0..<7 {
                        let x = bounds.minX + stepX * (CGFloat(col) + (row.isMultiple(of: 2) ? 0.5 : 0.9))
                        let y = bounds.minY + stepY * (CGFloat(row) + 0.5)
                        layer.fill(star(cx: x, cy: y, r: 5.5),
                                   with: .color(item.accent.opacity(0.75)))
                    }
                }
            case "waves":
                for row in 0..<6 {
                    var wave = Path()
                    let y = bounds.minY + bounds.height * (0.12 + CGFloat(row) * 0.16)
                    let step = bounds.width / 8
                    wave.move(to: CGPoint(x: bounds.minX, y: y))
                    for i in 0..<8 {
                        let x = bounds.minX + step * CGFloat(i)
                        wave.addQuadCurve(to: CGPoint(x: x + step, y: y),
                                          control: CGPoint(x: x + step / 2,
                                                           y: y + (i.isMultiple(of: 2) ? -9 : 9)))
                    }
                    // The wave is a painted line with a body: a soft
                    // shadow pass beneath it, then the light line.
                    var waveShadow = Path()
                    waveShadow.move(to: CGPoint(x: bounds.minX, y: y + 2.2))
                    for i in 0..<8 {
                        let x = bounds.minX + step * CGFloat(i)
                        waveShadow.addQuadCurve(to: CGPoint(x: x + step, y: y + 2.2),
                                                control: CGPoint(x: x + step / 2,
                                                                 y: y + 2.2 + (i.isMultiple(of: 2) ? -9 : 9)))
                    }
                    layer.stroke(waveShadow, with: .color(item.accent.opacity(0.18)), lineWidth: 2.6)
                    layer.stroke(wave, with: .color(Color.white.opacity(0.55)), lineWidth: 2)
                }
            case "petals":
                // Petals at rest on the wall: paired ellipses, one
                // pale, one in the accent, scattered where a breeze
                // through the window might have left them.
                for i in 0..<16 {
                    let x = bounds.minX + bounds.width * CGFloat((i * 23 + 7) % 88 + 6) / 100
                    let y = bounds.minY + bounds.height * CGFloat((i * 29 + 11) % 82 + 9) / 100
                    let s = 0.8 + CGFloat((i * 7) % 5) / 10
                    layer.fill(ellipse(cx: x, cy: y + 1.6 * s, w: 13 * s, h: 8 * s),
                               with: .color(Color.black.opacity(0.05)))
                    layer.fill(ellipse(cx: x, cy: y, w: 13 * s, h: 8 * s),
                               with: .color(item.accent.opacity(0.40)))
                    layer.fill(ellipse(cx: x + 5 * s, cy: y + 3 * s, w: 9 * s, h: 6 * s),
                               with: .color(Color.white.opacity(0.45)))
                }
            case "bands":
                // Evening bands, deepening as they fall: the wall as a
                // quiet horizon all of its own.
                let bands = 5
                for i in 0..<bands {
                    let y = bounds.minY + bounds.height * CGFloat(i) / CGFloat(bands)
                    layer.fill(Path(CGRect(x: bounds.minX, y: y,
                                           width: bounds.width,
                                           height: bounds.height / CGFloat(bands) + 1)),
                               with: .color(i.isMultiple(of: 2)
                                            ? item.accent.opacity(0.10 + Double(i) * 0.035)
                                            : Color.white.opacity(0.10)))
                }
            case "leaves":
                let cols = 5
                let rows = 4
                let cellW = bounds.width / CGFloat(cols)
                let cellH = bounds.height / CGFloat(rows)
                for r in 0..<rows {
                    for c in 0..<cols {
                        let cx = bounds.minX + (CGFloat(c) + (r.isMultiple(of: 2) ? 0.45 : 0.85)) * cellW
                        let cy = bounds.minY + (CGFloat(r) + 0.5) * cellH
                        var leaf = Path()
                        leaf.move(to: CGPoint(x: cx, y: cy - cellH * 0.18))
                        leaf.addQuadCurve(to: CGPoint(x: cx, y: cy + cellH * 0.18),
                                          control: CGPoint(x: cx + cellW * 0.16, y: cy))
                        leaf.addQuadCurve(to: CGPoint(x: cx, y: cy - cellH * 0.18),
                                          control: CGPoint(x: cx - cellW * 0.16, y: cy))
                        layer.fill(leaf, with: .color(item.accent.opacity(0.24)))
                        var stem = Path()
                        stem.move(to: CGPoint(x: cx, y: cy - cellH * 0.14))
                        stem.addLine(to: CGPoint(x: cx, y: cy + cellH * 0.22))
                        layer.stroke(stem, with: .color(item.accent.opacity(0.32)), lineWidth: 1)
                    }
                }
            case "terracotta":
                // Sun-baked plaster warmth with layered terracotta arches
                let cols = 4
                let archW = bounds.width / CGFloat(cols)
                for i in 0..<cols {
                    let ar = CGRect(x: bounds.minX + CGFloat(i) * archW + archW * 0.08,
                                    y: bounds.minY + bounds.height * 0.14,
                                    width: archW * 0.84, height: bounds.height * 0.78)
                    var arch = Path()
                    arch.move(to: CGPoint(x: ar.minX, y: ar.maxY))
                    arch.addLine(to: CGPoint(x: ar.minX, y: ar.minY + ar.width * 0.5))
                    arch.addArc(center: CGPoint(x: ar.midX, y: ar.minY + ar.width * 0.5),
                                radius: ar.width * 0.5, startAngle: .degrees(180),
                                endAngle: .degrees(0), clockwise: false)
                    arch.addLine(to: CGPoint(x: ar.maxX, y: ar.maxY))
                    arch.closeSubpath()
                    layer.fill(arch, with: .color(item.accent.opacity(0.18)))
                    layer.stroke(arch, with: .color(item.accent.opacity(0.30)), lineWidth: 1.2)
                }
            default:
                break
            }
        }
    }

    static func floorSurface(_ ctx: inout GraphicsContext, in path: Path,
                             bounds: CGRect, item: MolibooRoomItem, perspective: Bool) {
        ctx.drawLayer { layer in
            layer.clip(to: path)
            layer.fill(Path(bounds),
                       with: .linearGradient(
                        Gradient(colors: [item.secondary, item.primary]),
                        startPoint: CGPoint(x: bounds.midX, y: bounds.minY),
                        endPoint: CGPoint(x: bounds.midX, y: bounds.maxY)))
            let line = item.accent.opacity(0.55)
            if item.motif == "checker" {
                let rows = 5
                let cols = 8
                func rowY(_ row: Int) -> CGFloat {
                    let t = CGFloat(row) / CGFloat(rows)
                    return bounds.minY + bounds.height * (perspective ? pow(t, 1.32) : t)
                }
                func colX(_ col: Int, atY y: CGFloat) -> CGFloat {
                    let f = (y - bounds.minY) / max(1, bounds.height)
                    let spread = perspective ? 0.14 * (1 - f) : 0
                    let t = CGFloat(col) / CGFloat(cols)
                    return bounds.minX + bounds.width * (spread + t * (1 - spread * 2))
                }
                for r in 0..<rows {
                    let y0 = rowY(r), y1 = rowY(r + 1)
                    for c in 0..<cols {
                        let poly = polygon([
                            CGPoint(x: colX(c, atY: y0), y: y0),
                            CGPoint(x: colX(c + 1, atY: y0), y: y0),
                            CGPoint(x: colX(c + 1, atY: y1), y: y1),
                            CGPoint(x: colX(c, atY: y1), y: y1),
                        ])
                        let light = (r + c).isMultiple(of: 2)
                        layer.fill(poly, with: .color(light ? item.primary : item.secondary))
                        layer.stroke(poly, with: .color(item.accent.opacity(0.35)), lineWidth: 0.8)
                    }
                }
            } else if item.motif == "tatami" {
                let rows = 3
                let cols = 4
                for r in 0..<rows {
                    let y0 = bounds.minY + bounds.height * CGFloat(r) / CGFloat(rows)
                    let y1 = bounds.minY + bounds.height * CGFloat(r + 1) / CGFloat(rows)
                    for c in 0..<cols {
                        let x0 = bounds.minX + bounds.width * CGFloat(c) / CGFloat(cols)
                        let x1 = bounds.minX + bounds.width * CGFloat(c + 1) / CGFloat(cols)
                        let mat = CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
                        layer.fill(Path(mat), with: .color((r + c).isMultiple(of: 2) ? item.primary : item.secondary))
                        layer.stroke(Path(mat), with: .color(item.accent.opacity(0.85)), lineWidth: 2.2)
                    }
                }
            } else if item.motif == "herringbone" {
                // Short planks laid point to point: alternating
                // diagonal strokes, row by row, so the zigzag reads
                // flat in a thumbnail and in perspective in the room.
                // Each plank is two passes now -- a body in one of
                // three wood tones, then a fine grain line down its
                // length -- so the zigzag is timber, not ribbon.
                let rows = 6
                let cols = 10
                let cellW = bounds.width / CGFloat(cols)
                let cellH = bounds.height / CGFloat(rows)
                for row in 0..<rows {
                    for col in 0..<cols {
                        let x = bounds.minX + cellW * CGFloat(col)
                        let y = bounds.minY + cellH * CGFloat(row)
                        var plank = Path()
                        if (row + col).isMultiple(of: 2) {
                            plank.move(to: CGPoint(x: x, y: y + cellH))
                            plank.addLine(to: CGPoint(x: x + cellW, y: y))
                        } else {
                            plank.move(to: CGPoint(x: x, y: y))
                            plank.addLine(to: CGPoint(x: x + cellW, y: y + cellH))
                        }
                        let tone = (row * 3 + col) % 3
                        layer.stroke(plank,
                                     with: .color(tone == 0 ? item.primary
                                                  : tone == 1 ? item.secondary
                                                  : item.accent.opacity(0.80)),
                                     style: StrokeStyle(lineWidth: cellH * 0.62, lineCap: .square))
                        layer.stroke(plank, with: .color(Color.white.opacity(0.10)),
                                     style: StrokeStyle(lineWidth: 1.1, lineCap: .square))
                    }
                }
            } else if item.motif == "stones" {
                // River stones: rounded ellipses in a loose grid,
                // each one shaded like a pebble -- lit from above,
                // dark at its rim where it meets the grout -- so the
                // floor is stones, not grey coins.
                let rows = 4
                let cols = 7
                let cellW = bounds.width / CGFloat(cols)
                let cellH = bounds.height / CGFloat(rows)
                for row in 0..<rows {
                    for col in 0..<cols {
                        let jitter = CGFloat(((row * 7 + col) * 13) % 10) / 100
                        let cx = bounds.minX + cellW * (CGFloat(col) + 0.5 + jitter - 0.05)
                        let cy = bounds.minY + cellH * (CGFloat(row) + 0.5)
                        let tone = (row * 3 + col) % 3
                        let base = tone == 0 ? item.secondary
                            : tone == 1 ? item.primary : item.accent
                        let stone = ellipse(cx: cx, cy: cy,
                                            w: cellW * 0.86, h: cellH * 0.80)
                        layer.fill(stone, with: .radialGradient(
                            Gradient(colors: [base.opacity(0.55), base]),
                            center: CGPoint(x: cx - cellW * 0.12, y: cy - cellH * 0.12),
                            startRadius: 0, endRadius: cellW * 0.5))
                        layer.stroke(stone, with: .color(item.accent.opacity(0.35)),
                                     lineWidth: 1)
                        layer.fill(ellipse(cx: cx - cellW * 0.14, cy: cy - cellH * 0.14,
                                           w: cellW * 0.30, h: cellH * 0.20),
                                   with: .color(Color.white.opacity(0.16)))
                    }
                }
            } else if item.motif == "tiles" {
                // Handmade tiles: every square its own slight tone
                // and its own fall of light, grout in the darker
                // tone between them -- no two tiles quite alike,
                // which is what handmade means.
                let rows = 5
                let cols = 8
                func rowY(_ row: Int) -> CGFloat {
                    let t = CGFloat(row) / CGFloat(rows)
                    return bounds.minY + bounds.height * (perspective ? t * t * 0.6 + t * 0.4 : t)
                }
                func colX(_ col: Int, atY y: CGFloat) -> CGFloat {
                    let t = CGFloat(col) / CGFloat(cols)
                    if !perspective { return bounds.minX + bounds.width * t }
                    let f = (y - bounds.minY) / max(1, bounds.height)
                    let inset = 0.14 * (1 - f)
                    return bounds.minX + bounds.width * (inset + t * (1 - inset * 2))
                }
                for row in 0..<rows {
                    for col in 0..<cols {
                        let y0 = rowY(row), y1 = rowY(row + 1)
                        let tile = polygon([CGPoint(x: colX(col, atY: y0), y: y0),
                                            CGPoint(x: colX(col + 1, atY: y0), y: y0),
                                            CGPoint(x: colX(col + 1, atY: y1), y: y1),
                                            CGPoint(x: colX(col, atY: y1), y: y1)])
                        let tone = (row * 5 + col * 3) % 4
                        layer.fill(tile, with: .linearGradient(
                            Gradient(colors: [tone == 0 ? item.primary.opacity(0.82)
                                                : tone == 1 ? item.primary
                                                : tone == 2 ? item.secondary.opacity(0.9)
                                                : item.primary.opacity(0.92),
                                              item.secondary]),
                            startPoint: CGPoint(x: bounds.midX, y: y0),
                            endPoint: CGPoint(x: bounds.midX, y: y1)))
                    }
                }
                for row in 0...rows {
                    let y = rowY(row)
                    var p = Path()
                    p.move(to: CGPoint(x: bounds.minX, y: y))
                    p.addLine(to: CGPoint(x: bounds.maxX, y: y))
                    layer.stroke(p, with: .color(item.secondary.opacity(0.85)), lineWidth: 2)
                }
                for col in 0...cols {
                    let t = CGFloat(col) / CGFloat(cols)
                    let topX = perspective
                        ? bounds.minX + bounds.width * (0.14 + t * 0.72)
                        : bounds.minX + bounds.width * t
                    var p = Path()
                    p.move(to: CGPoint(x: topX, y: bounds.minY))
                    p.addLine(to: CGPoint(x: bounds.minX + bounds.width * t, y: bounds.maxY))
                    layer.stroke(p, with: .color(item.secondary.opacity(0.85)), lineWidth: 2)
                }
            } else {
                // Boards running away from the viewer, each one its
                // own length of timber: a tone of its own, grain
                // streaking along its length, then the seams -- a
                // dark line with a hair of light beside it, the way
                // a bevel catches the window.
                let cols = 9
                func edgeX(_ col: Int, atY y: CGFloat) -> CGFloat {
                    let t = CGFloat(col) / CGFloat(cols)
                    if !perspective { return bounds.minX + bounds.width * t }
                    let f = (y - bounds.minY) / max(1, bounds.height)
                    let inset = 0.14 * (1 - f)
                    return bounds.minX + bounds.width * (inset + t * (1 - inset * 2))
                }
                for col in 0..<cols {
                    let plank = polygon([
                        CGPoint(x: edgeX(col, atY: bounds.minY), y: bounds.minY),
                        CGPoint(x: edgeX(col + 1, atY: bounds.minY), y: bounds.minY),
                        CGPoint(x: edgeX(col + 1, atY: bounds.maxY), y: bounds.maxY),
                        CGPoint(x: edgeX(col, atY: bounds.maxY), y: bounds.maxY)])
                    let tone = (col * 29) % 4
                    layer.fill(plank, with: .color(tone == 0 ? item.primary.opacity(0.55)
                                                   : tone == 1 ? item.secondary.opacity(0.45)
                                                   : tone == 2 ? item.primary.opacity(0.30)
                                                   : item.accent.opacity(0.18)))
                    // Grain: two wavy streaks following the plank.
                    for g in 0..<2 {
                        let gf = 0.30 + CGFloat(g) * 0.38 + CGFloat((col * 13 + g * 7) % 10) / 60
                        var grain = Path()
                        let gx0 = edgeX(col, atY: bounds.minY)
                            + (edgeX(col + 1, atY: bounds.minY) - edgeX(col, atY: bounds.minY)) * gf
                        let gx1 = edgeX(col, atY: bounds.maxY)
                            + (edgeX(col + 1, atY: bounds.maxY) - edgeX(col, atY: bounds.maxY)) * gf
                        grain.move(to: CGPoint(x: gx0, y: bounds.minY))
                        grain.addQuadCurve(
                            to: CGPoint(x: gx1, y: bounds.maxY),
                            control: CGPoint(x: (gx0 + gx1) / 2 + (g == 0 ? 2.5 : -2.5),
                                             y: bounds.midY))
                        layer.stroke(grain, with: .color(item.accent.opacity(0.16)),
                                     lineWidth: 1.1)
                    }
                }
                for col in 0...cols {
                    let t = CGFloat(col) / CGFloat(cols)
                    let topX = perspective
                        ? bounds.minX + bounds.width * (0.14 + t * 0.72)
                        : bounds.minX + bounds.width * t
                    var p = Path()
                    p.move(to: CGPoint(x: topX, y: bounds.minY))
                    p.addLine(to: CGPoint(x: bounds.minX + bounds.width * t, y: bounds.maxY))
                    layer.stroke(p, with: .color(item.accent.opacity(0.75)), lineWidth: 1.6)
                    if col < cols {
                        var light = Path()
                        light.move(to: CGPoint(x: topX + 1.6, y: bounds.minY))
                        light.addLine(to: CGPoint(x: bounds.minX + bounds.width * t + 1.6,
                                                y: bounds.maxY))
                        layer.stroke(light, with: .color(Color.white.opacity(0.10)),
                                     lineWidth: 1)
                        let joinT = 0.25 + CGFloat((col * 37) % 50) / 100
                        let y = bounds.minY + bounds.height * joinT
                        let spread = perspective ? 0.14 * (1 - joinT) : 0
                        let x0 = bounds.minX + bounds.width * (spread + t * (1 - spread * 2))
                        let x1 = bounds.minX + bounds.width
                            * (spread + CGFloat(col + 1) / CGFloat(cols) * (1 - spread * 2))
                        var join = Path()
                        join.move(to: CGPoint(x: x0, y: y))
                        join.addLine(to: CGPoint(x: x1, y: y))
                        layer.stroke(join, with: .color(line.opacity(0.7)), lineWidth: 1.4)
                    }
                }
            }
            // One soft sheen across the whole floor, as if the
            // boards were polished where the light walks on them.
            layer.fill(Path(bounds), with: .linearGradient(
                Gradient(colors: [Color.white.opacity(0.05), Color.white.opacity(0),
                                  Color.black.opacity(0.04)]),
                startPoint: CGPoint(x: bounds.minX, y: bounds.minY),
                endPoint: CGPoint(x: bounds.maxX, y: bounds.maxY)))
        }
    }

    // MARK: Window, clock, picture

    private static func drawCozyCurtains(_ ctx: inout GraphicsContext,
                                         windowRect wr: CGRect,
                                         period: MolibooTimeOfDay,
                                         wall: MolibooRoomItem) {
        let rodY = wr.minY - wr.height * 0.045
        let rodX0 = wr.minX - wr.width * 0.22
        let rodX1 = wr.maxX + wr.width * 0.22
        var rod = Path()
        rod.move(to: CGPoint(x: rodX0, y: rodY))
        rod.addLine(to: CGPoint(x: rodX1, y: rodY))
        ctx.stroke(rod, with: .color(Color(red: 0.45, green: 0.34, blue: 0.22).opacity(0.85)), lineWidth: 2.6)
        for fx in [rodX0, rodX1] {
            ctx.fill(ellipse(cx: fx, cy: rodY, w: 7, h: 7),
                     with: .color(Color(red: 0.78, green: 0.62, blue: 0.36)))
        }
        let fabricLight = period.isDark
            ? Color(red: 0.44, green: 0.42, blue: 0.56)
            : Color(red: 0.96, green: 0.91, blue: 0.84)
        let fabricMid = period.isDark
            ? Color(red: 0.30, green: 0.28, blue: 0.42)
            : Color(red: 0.84, green: 0.76, blue: 0.67)
        let fabricShadow = period.isDark
            ? Color(red: 0.18, green: 0.17, blue: 0.28)
            : Color(red: 0.64, green: 0.55, blue: 0.48)

        for side in [-1.0, 1.0] {
            let isLeft = side < 0
            let outerX = isLeft ? rodX0 + 4 : rodX1 - 4
            let innerTopX = isLeft ? wr.minX + wr.width * 0.14 : wr.maxX - wr.width * 0.14
            let tieX = isLeft ? wr.minX - wr.width * 0.06 : wr.maxX + wr.width * 0.06
            let innerBotX = isLeft ? wr.minX + wr.width * 0.04 : wr.maxX - wr.width * 0.04
            let topY = rodY + 2
            let tieY = wr.minY + wr.height * 0.62
            let botY = wr.maxY + wr.height * 0.12

            var drape = Path()
            drape.move(to: CGPoint(x: outerX, y: topY))
            drape.addLine(to: CGPoint(x: innerTopX, y: topY))
            drape.addQuadCurve(to: CGPoint(x: tieX, y: tieY),
                               control: CGPoint(x: innerTopX + (isLeft ? 3 : -3), y: (topY + tieY) * 0.52))
            drape.addQuadCurve(to: CGPoint(x: innerBotX, y: botY),
                               control: CGPoint(x: tieX + (isLeft ? -2 : 2), y: (tieY + botY) * 0.55))
            drape.addLine(to: CGPoint(x: outerX, y: botY))
            drape.closeSubpath()

            ctx.drawLayer { layer in
                layer.translateBy(x: isLeft ? 3 : -3, y: 2)
                layer.fill(drape, with: .color(Color.black.opacity(0.16)))
            }
            ctx.fill(drape, with: .linearGradient(
                Gradient(colors: isLeft ? [fabricShadow, fabricMid, fabricLight] : [fabricLight, fabricMid, fabricShadow]),
                startPoint: CGPoint(x: min(outerX, innerTopX), y: topY),
                endPoint: CGPoint(x: max(outerX, innerTopX), y: topY)))
            var fold = Path()
            let midX = (outerX + innerTopX) * 0.52
            fold.move(to: CGPoint(x: midX, y: topY + 6))
            fold.addQuadCurve(to: CGPoint(x: (outerX + innerBotX) * 0.5, y: botY - 4),
                              control: CGPoint(x: (outerX + tieX) * 0.5, y: tieY))
            ctx.stroke(fold, with: .color(Color.white.opacity(period.isDark ? 0.14 : 0.34)), lineWidth: 1.5)
            // Secondary deeper pleat shadow for richer draped linen feel
            var fold2 = Path()
            let midX2 = outerX + (innerTopX - outerX) * 0.28
            fold2.move(to: CGPoint(x: midX2, y: topY + 5))
            fold2.addQuadCurve(to: CGPoint(x: outerX + (innerBotX - outerX) * 0.26, y: botY - 3),
                               control: CGPoint(x: outerX + (tieX - outerX) * 0.25, y: tieY))
            ctx.stroke(fold2, with: .color(Color.black.opacity(period.isDark ? 0.16 : 0.10)), lineWidth: 1.4)
            // Brass rings along the rod
            for r in 0..<4 {
                let rx = outerX + (innerTopX - outerX) * (0.14 + CGFloat(r) * 0.24)
                ctx.stroke(ellipse(cx: rx, cy: rodY + 1.5, w: 4.5, h: 4.5),
                           with: .color(Color(red: 0.78, green: 0.62, blue: 0.36)), lineWidth: 1.2)
            }
            // Gathered tie-back band
            var tie = Path()
            tie.move(to: CGPoint(x: outerX, y: tieY - 1))
            tie.addQuadCurve(to: CGPoint(x: tieX, y: tieY),
                             control: CGPoint(x: (outerX + tieX) * 0.5, y: tieY + 3))
            ctx.stroke(tie, with: .color(Color(red: 0.76, green: 0.58, blue: 0.34).opacity(0.9)), lineWidth: 2.2)
        }
    }

    private static func window(_ ctx: inout GraphicsContext, in rect: CGRect,
                               period: MolibooTimeOfDay, now: Date, wall: MolibooRoomItem) {
        func arch(_ r: CGRect) -> Path {
            var path = Path()
            path.move(to: CGPoint(x: r.minX, y: r.maxY))
            path.addLine(to: CGPoint(x: r.minX, y: r.minY + r.width / 2))
            path.addArc(center: CGPoint(x: r.midX, y: r.minY + r.width / 2),
                        radius: r.width / 2, startAngle: .degrees(180),
                        endAngle: .degrees(0), clockwise: false)
            path.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
            path.closeSubpath()
            return path
        }
        let frame = Color(red: 0.97, green: 0.95, blue: 0.90)
        // The frame has depth: a shadow where it meets the wall,
        // the painted wood itself lit from the room side, and a
        // darker reveal where the frame turns into the glass.
        ctx.fill(arch(rect.insetBy(dx: -8, dy: -8)), with: .color(Color.black.opacity(0.10)))
        vShade(&ctx, arch(rect.insetBy(dx: -5, dy: -5)),
               in: rect.insetBy(dx: -5, dy: -5),
               top: frame, bottom: Color(red: 0.88, green: 0.84, blue: 0.76))
        ctx.drawLayer { layer in
            layer.clip(to: arch(rect))
            layer.fill(Path(rect),
                       with: .linearGradient(
                        Gradient(colors: period.sky),
                        startPoint: CGPoint(x: rect.midX, y: rect.minY),
                        endPoint: CGPoint(x: rect.midX, y: rect.maxY)))
            let hour = CGFloat(Calendar.current.component(.hour, from: now))
                + CGFloat(Calendar.current.component(.minute, from: now)) / 60
            if period == .night {
                // The moon, and stars that stay where they were put.
                let mx = rect.minX + rect.width * 0.70
                let my = rect.minY + rect.height * 0.20
                glow(&layer, cx: mx, cy: my, w: rect.width * 0.85, h: rect.width * 0.85,
                     colour: Color(red: 0.92, green: 0.90, blue: 0.78), strength: 0.35)
                layer.fill(ellipse(cx: mx, cy: my, w: rect.width * 0.30, h: rect.width * 0.30),
                           with: .radialGradient(
                            Gradient(colors: [Color(red: 0.99, green: 0.97, blue: 0.90),
                                              Color(red: 0.90, green: 0.86, blue: 0.72)]),
                            center: CGPoint(x: mx - rect.width * 0.04, y: my - rect.width * 0.04),
                            startRadius: 0, endRadius: rect.width * 0.16))
                // Craters, quiet grey freckles on the lit face.
                for (fx, fy, s) in [(-0.25, -0.20, 1.0), (0.22, 0.28, 0.7), (-0.30, 0.30, 0.55)] as [(CGFloat, CGFloat, CGFloat)] {
                    layer.fill(ellipse(cx: mx + fx * rect.width * 0.26,
                                       cy: my + fy * rect.width * 0.26,
                                       w: rect.width * 0.075 * s, h: rect.width * 0.075 * s),
                               with: .color(Color(red: 0.80, green: 0.78, blue: 0.66).opacity(0.5)))
                }
                layer.fill(ellipse(cx: mx + rect.width * 0.09, cy: my - rect.height * 0.02,
                                   w: rect.width * 0.26, h: rect.width * 0.26),
                           with: .color(period.sky[0]))
                for i in 0..<14 {
                    let x = rect.minX + rect.width * CGFloat((i * 29 + 11) % 90 + 5) / 100
                    let y = rect.minY + rect.height * CGFloat((i * 17 + 7) % 55 + 5) / 100
                    layer.fill(star(cx: x, cy: y, r: 3),
                               with: .color(Color.white.opacity(0.9)))
                }
            } else {
                // The sun where the hour puts it: low at the edges of
                // the day, high in the middle, never a fixed sticker.
                let dayT = min(1, max(0, (hour - 6) / 13))
                let sx = rect.minX + rect.width * (0.16 + dayT * 0.68)
                let sy = rect.minY + rect.height * (0.52 - sin(dayT * .pi) * 0.36)
                layer.fill(ellipse(cx: sx, cy: sy, w: rect.width * 0.46, h: rect.width * 0.46),
                           with: .radialGradient(
                            Gradient(colors: [Color(red: 1, green: 0.86, blue: 0.50).opacity(0.85),
                                              Color(red: 1, green: 0.86, blue: 0.50).opacity(0)]),
                            center: CGPoint(x: sx, y: sy), startRadius: 0,
                            endRadius: rect.width * 0.23))
                layer.fill(ellipse(cx: sx, cy: sy, w: rect.width * 0.22, h: rect.width * 0.22),
                           with: .color(Color(red: 1, green: 0.88, blue: 0.54)))
                // Two quiet clouds, shaded like clouds: lit on
                // top, grey-bellied underneath, a wisp trailing.
                for (cx, cy, s) in [(0.30, 0.22, 1.0), (0.74, 0.36, 0.7)] as [(CGFloat, CGFloat, CGFloat)] {
                    let x = rect.minX + rect.width * cx
                    let y = rect.minY + rect.height * cy
                    let alpha = period == .evening ? 0.55 : 0.9
                    let belly = Color(red: 0.62, green: 0.66, blue: 0.78).opacity(alpha * 0.55)
                    layer.fill(ellipse(cx: x, cy: y + rect.height * 0.028 * s,
                                       w: rect.width * 0.44 * s, h: rect.height * 0.095 * s),
                               with: .color(belly))
                    layer.fill(ellipse(cx: x, cy: y, w: rect.width * 0.42 * s, h: rect.height * 0.09 * s),
                               with: .color(Color.white.opacity(alpha)))
                    layer.fill(ellipse(cx: x - rect.width * 0.08 * s, cy: y - rect.height * 0.03 * s,
                                       w: rect.width * 0.24 * s, h: rect.height * 0.09 * s),
                               with: .color(Color.white.opacity(alpha)))
                    layer.fill(ellipse(cx: x + rect.width * 0.10 * s, cy: y - rect.height * 0.018 * s,
                                       w: rect.width * 0.20 * s, h: rect.height * 0.07 * s),
                               with: .color(Color.white.opacity(alpha * 0.9)))
                }
            }
            // A far hill range first, paler and higher, so the near
            // hills have somewhere to be in front of.
            var farHills = Path()
            farHills.move(to: CGPoint(x: rect.minX, y: rect.maxY))
            farHills.addLine(to: CGPoint(x: rect.minX, y: rect.minY + rect.height * 0.70))
            farHills.addQuadCurve(to: CGPoint(x: rect.midX, y: rect.minY + rect.height * 0.62),
                                  control: CGPoint(x: rect.minX + rect.width * 0.25,
                                                   y: rect.minY + rect.height * 0.52))
            farHills.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY + rect.height * 0.72),
                                  control: CGPoint(x: rect.minX + rect.width * 0.78,
                                                   y: rect.minY + rect.height * 0.58))
            farHills.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            farHills.closeSubpath()
            layer.fill(farHills, with: .linearGradient(
                Gradient(colors: [period.ground.opacity(0.30), period.ground.opacity(0.55)]),
                startPoint: CGPoint(x: rect.midX, y: rect.minY + rect.height * 0.52),
                endPoint: CGPoint(x: rect.midX, y: rect.maxY)))
            // Hills and one tree, in the period's own ground tone:
            // the near range shaded from its lit ridge down to the
            // valley, with two small tree blobs riding the ridge.
            var hills = Path()
            hills.move(to: CGPoint(x: rect.minX, y: rect.maxY))
            hills.addLine(to: CGPoint(x: rect.minX, y: rect.minY + rect.height * 0.80))
            hills.addQuadCurve(to: CGPoint(x: rect.midX, y: rect.minY + rect.height * 0.74),
                               control: CGPoint(x: rect.minX + rect.width * 0.25,
                                                y: rect.minY + rect.height * 0.66))
            hills.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY + rect.height * 0.82),
                               control: CGPoint(x: rect.minX + rect.width * 0.78,
                                                y: rect.minY + rect.height * 0.70))
            hills.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            hills.closeSubpath()
            layer.fill(hills, with: .linearGradient(
                Gradient(colors: [period.ground.opacity(0.85), period.ground]),
                startPoint: CGPoint(x: rect.midX, y: rect.minY + rect.height * 0.66),
                endPoint: CGPoint(x: rect.midX, y: rect.maxY)))
            for (fx, fy, s) in [(0.58, 0.72, 0.7), (0.84, 0.78, 0.55)] as [(CGFloat, CGFloat, CGFloat)] {
                let bx = rect.minX + rect.width * fx
                let by = rect.minY + rect.height * fy
                layer.fill(ellipse(cx: bx, cy: by, w: rect.width * 0.16 * s, h: rect.height * 0.13 * s),
                           with: .color(period.ground.opacity(0.9)))
                layer.fill(ellipse(cx: bx - rect.width * 0.03 * s, cy: by - rect.height * 0.03 * s,
                                   w: rect.width * 0.10 * s, h: rect.height * 0.09 * s),
                           with: .color(period.ground.opacity(0.75)))
            }
            let tx = rect.minX + rect.width * 0.18
            layer.fill(Path(CGRect(x: tx - 1.6, y: rect.minY + rect.height * 0.72,
                                   width: 3.2, height: rect.height * 0.16)),
                       with: .color(Color(red: 0.36, green: 0.26, blue: 0.18)))
            layer.fill(ellipse(cx: tx, cy: rect.minY + rect.height * 0.66,
                               w: rect.width * 0.24, h: rect.height * 0.20),
                       with: .radialGradient(
                        Gradient(colors: [period.ground.opacity(0.70), period.ground.opacity(0.95)]),
                        center: CGPoint(x: tx - rect.width * 0.04, y: rect.minY + rect.height * 0.60),
                        startRadius: 0, endRadius: rect.width * 0.13))
            // Glass sheen: one quiet diagonal of reflected light,
            // dimmer after dark so the night stays outside.
            layer.fill(polygon([CGPoint(x: rect.minX + rect.width * 0.08, y: rect.maxY),
                                CGPoint(x: rect.minX + rect.width * 0.42, y: rect.minY),
                                CGPoint(x: rect.minX + rect.width * 0.62, y: rect.minY),
                                CGPoint(x: rect.minX + rect.width * 0.28, y: rect.maxY)]),
                       with: .color(Color.white.opacity(period.isDark ? 0.05 : 0.13)))
        }
        // The reveal: a soft shadow just inside the frame, where
        // the wall's thickness turns towards the glass.
        ctx.stroke(arch(rect), with: .color(Color.black.opacity(0.10)), lineWidth: 3)
        // Panes and sill: each mullion casts a hair of shadow on
        // the glass before it is painted itself.
        var paneShadow = Path()
        paneShadow.move(to: CGPoint(x: rect.midX + 1.5, y: rect.minY))
        paneShadow.addLine(to: CGPoint(x: rect.midX + 1.5, y: rect.maxY))
        paneShadow.move(to: CGPoint(x: rect.minX, y: rect.minY + rect.height * 0.52 + 1.5))
        paneShadow.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + rect.height * 0.52 + 1.5))
        ctx.stroke(paneShadow, with: .color(Color.black.opacity(0.12)), lineWidth: 4)
        var panes = Path()
        panes.move(to: CGPoint(x: rect.midX, y: rect.minY))
        panes.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        panes.move(to: CGPoint(x: rect.minX, y: rect.minY + rect.height * 0.52))
        panes.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + rect.height * 0.52))
        ctx.stroke(panes, with: .color(frame), lineWidth: 4)
        let sill = CGRect(x: rect.minX - 8, y: rect.maxY + 2,
                          width: rect.width + 16, height: 7)
        ctx.fill(Path(CGRect(x: sill.minX + 2, y: sill.maxY, width: sill.width - 4, height: 4)),
                 with: .color(Color.black.opacity(0.10)))
        vShade(&ctx, Path(roundedRect: sill, cornerRadius: 3.5), in: sill,
               top: Color.white.opacity(0.98), bottom: Color(red: 0.86, green: 0.82, blue: 0.74))
        // Curtains in the wall's accent, tied back -- and folded:
        // each curtain is shaded in vertical folds, light on the
        // ridges, shade in the valleys, with a darker tie band
        // gathering it at the middle.
        for side in [CGFloat(-1), CGFloat(1)] {
            let x = side < 0 ? rect.minX - rect.width * 0.10 : rect.maxX - rect.width * 0.06
            var curtain = Path()
            curtain.move(to: CGPoint(x: x, y: rect.minY - 4))
            curtain.addQuadCurve(
                to: CGPoint(x: x + rect.width * 0.16, y: rect.minY - 4),
                control: CGPoint(x: x + rect.width * 0.08, y: rect.minY + 4))
            curtain.addQuadCurve(
                to: CGPoint(x: x + rect.width * 0.05, y: rect.maxY + 6),
                control: CGPoint(x: x + rect.width * (side < 0 ? 0.02 : 0.14),
                                 y: rect.midY))
            curtain.addQuadCurve(
                to: CGPoint(x: x, y: rect.minY - 4),
                control: CGPoint(x: x - rect.width * 0.04, y: rect.midY))
            curtain.closeSubpath()
            ctx.fill(curtain, with: .color(wall.accent.opacity(0.78)))
            ctx.drawLayer { layer in
                layer.clip(to: curtain)
                let folds = 4
                for i in 0..<folds {
                    let fx = x - rect.width * 0.05 + rect.width * 0.065 * CGFloat(i)
                    layer.fill(Path(CGRect(x: fx, y: rect.minY - 4,
                                           width: rect.width * 0.030, height: rect.height + 12)),
                               with: .color(Color.black.opacity(0.07)))
                    layer.fill(Path(CGRect(x: fx + rect.width * 0.030, y: rect.minY - 4,
                                           width: rect.width * 0.016, height: rect.height + 12)),
                               with: .color(Color.white.opacity(0.10)))
                }
                // The tie band, and the shade the gathered cloth
                // throws below it.
                layer.fill(Path(CGRect(x: x - rect.width * 0.06,
                                       y: rect.minY + rect.height * 0.52,
                                       width: rect.width * 0.26, height: rect.height * 0.07)),
                           with: .color(wall.accent.opacity(0.9)))
                layer.fill(Path(CGRect(x: x - rect.width * 0.06,
                                       y: rect.minY + rect.height * 0.59,
                                       width: rect.width * 0.26, height: rect.height * 0.10)),
                           with: .linearGradient(
                            Gradient(colors: [Color.black.opacity(0.08), Color.black.opacity(0)]),
                            startPoint: CGPoint(x: rect.midX, y: rect.minY + rect.height * 0.59),
                            endPoint: CGPoint(x: rect.midX, y: rect.minY + rect.height * 0.69)))
            }
        }
    }

    private static func clock(_ ctx: inout GraphicsContext, centre: CGPoint,
                              radius: CGFloat, now: Date) {
        softShadow(&ctx, cx: centre.x, cy: centre.y + radius * 0.14,
                   w: radius * 2.2, h: radius * 2.2, strength: 0.12)
        // A wooden rim with a turned profile: dark at its foot,
        // lit at its crown, and a brass hairline inside it.
        ctx.fill(ellipse(cx: centre.x, cy: centre.y, w: radius * 2.2, h: radius * 2.2),
                 with: .linearGradient(
                    Gradient(colors: [Color(red: 0.62, green: 0.48, blue: 0.35),
                                      Color(red: 0.42, green: 0.31, blue: 0.22)]),
                    startPoint: CGPoint(x: centre.x, y: centre.y - radius * 1.1),
                    endPoint: CGPoint(x: centre.x, y: centre.y + radius * 1.1)))
        ctx.stroke(ellipse(cx: centre.x, cy: centre.y, w: radius * 2.02, h: radius * 2.02),
                   with: .color(Color(red: 0.85, green: 0.68, blue: 0.42).opacity(0.8)),
                   lineWidth: 1.4)
        // The face: warm paper, brighter where the window finds it.
        ctx.fill(ellipse(cx: centre.x, cy: centre.y, w: radius * 2, h: radius * 2),
                 with: .radialGradient(
                    Gradient(colors: [Color(red: 0.99, green: 0.97, blue: 0.92),
                                      Color(red: 0.93, green: 0.89, blue: 0.80)]),
                    center: CGPoint(x: centre.x - radius * 0.3, y: centre.y - radius * 0.3),
                    startRadius: 0, endRadius: radius * 1.15))
        for i in 0..<12 {
            let angle = CGFloat(i) * .pi / 6
            let quarter = i % 3 == 0
            let inner = radius * (quarter ? 0.70 : 0.78)
            var tick = Path()
            tick.move(to: CGPoint(x: centre.x + sin(angle) * inner,
                                  y: centre.y - cos(angle) * inner))
            tick.addLine(to: CGPoint(x: centre.x + sin(angle) * radius * 0.86,
                                     y: centre.y - cos(angle) * radius * 0.86))
            ctx.stroke(tick, with: .color(Color.black.opacity(quarter ? 0.75 : 0.45)),
                       style: StrokeStyle(lineWidth: quarter ? 2.2 : 1.4, lineCap: .round))
        }
        let parts = Calendar.current.dateComponents([.hour, .minute], from: now)
        let minute = CGFloat(parts.minute ?? 0)
        let hour = CGFloat((parts.hour ?? 0) % 12) + minute / 60
        func hand(_ turns: CGFloat, _ length: CGFloat, _ width: CGFloat) {
            // Each hand casts the faintest shadow on the face.
            var shade = Path()
            shade.move(to: CGPoint(x: centre.x, y: centre.y + 1.2))
            shade.addLine(to: CGPoint(x: centre.x + sin(turns * 2 * .pi) * length,
                                        y: centre.y + 1.2 - cos(turns * 2 * .pi) * length))
            ctx.stroke(shade, with: .color(Color.black.opacity(0.14)),
                       style: StrokeStyle(lineWidth: width, lineCap: .round))
            var path = Path()
            path.move(to: centre)
            path.addLine(to: CGPoint(x: centre.x + sin(turns * 2 * .pi) * length,
                                     y: centre.y - cos(turns * 2 * .pi) * length))
            ctx.stroke(path, with: .color(Color.black.opacity(0.82)),
                       style: StrokeStyle(lineWidth: width, lineCap: .round))
        }
        hand(hour / 12, radius * 0.52, 3)
        hand(minute / 60, radius * 0.76, 2.2)
        ctx.fill(ellipse(cx: centre.x, cy: centre.y, w: 5.5, h: 5.5),
                 with: .color(Color(red: 0.72, green: 0.40, blue: 0.28)))
        ctx.fill(ellipse(cx: centre.x - 1, cy: centre.y - 1, w: 2.2, h: 2.2),
                 with: .color(Color(red: 0.92, green: 0.62, blue: 0.46)))
        // Glass: one quiet crescent of reflected light, upper left.
        var sheen = Path()
        sheen.addArc(center: centre, radius: radius * 0.80,
                     startAngle: .degrees(185), endAngle: .degrees(262), clockwise: false)
        ctx.stroke(sheen, with: .color(Color.white.opacity(0.20)),
                   style: StrokeStyle(lineWidth: radius * 0.13, lineCap: .round))
    }

    private static func framedHill(_ ctx: inout GraphicsContext, in rect: CGRect) {
        // A small painting in a wooden frame: the frame shaded
        // like wood, a gilt hairline inside it, then the painting
        // itself with sky, sun and two hills, and glass over all.
        softShadow(&ctx, cx: rect.midX, cy: rect.maxY + 1.5, w: rect.width * 0.96,
                   h: 5, strength: 0.10)
        vShade(&ctx, Path(roundedRect: rect, cornerRadius: 4), in: rect,
               top: Color(red: 0.60, green: 0.46, blue: 0.34),
               bottom: Color(red: 0.42, green: 0.31, blue: 0.22))
        let inner = rect.insetBy(dx: 4, dy: 4)
        ctx.stroke(Path(roundedRect: inner, cornerRadius: 2),
                   with: .color(Color(red: 0.88, green: 0.72, blue: 0.44).opacity(0.85)),
                   lineWidth: 1.2)
        ctx.drawLayer { layer in
            layer.clip(to: Path(roundedRect: inner, cornerRadius: 2))
            layer.fill(Path(inner), with: .linearGradient(
                Gradient(colors: [Color(red: 0.72, green: 0.84, blue: 0.93),
                                  Color(red: 0.88, green: 0.93, blue: 0.96)]),
                startPoint: CGPoint(x: inner.midX, y: inner.minY),
                endPoint: CGPoint(x: inner.midX, y: inner.maxY)))
            glow(&layer, cx: inner.minX + inner.width * 0.74, cy: inner.minY + inner.height * 0.26,
                 w: inner.width * 0.55, h: inner.width * 0.55,
                 colour: Color(red: 0.98, green: 0.82, blue: 0.45), strength: 0.5)
            layer.fill(ellipse(cx: inner.minX + inner.width * 0.74,
                               cy: inner.minY + inner.height * 0.26,
                               w: inner.width * 0.26, h: inner.width * 0.26),
                       with: .color(Color(red: 0.98, green: 0.80, blue: 0.42)))
            var farHill = Path()
            farHill.move(to: CGPoint(x: inner.minX, y: inner.maxY))
            farHill.addQuadCurve(to: CGPoint(x: inner.maxX, y: inner.maxY),
                                 control: CGPoint(x: inner.minX + inner.width * 0.30,
                                                  y: inner.minY + inner.height * 0.42))
            farHill.closeSubpath()
            layer.fill(farHill, with: .color(Color(red: 0.55, green: 0.72, blue: 0.52).opacity(0.65)))
            var hill = Path()
            hill.move(to: CGPoint(x: inner.minX, y: inner.maxY))
            hill.addQuadCurve(to: CGPoint(x: inner.maxX, y: inner.maxY),
                              control: CGPoint(x: inner.midX, y: inner.minY + inner.height * 0.30))
            hill.closeSubpath()
            layer.fill(hill, with: .linearGradient(
                Gradient(colors: [Color(red: 0.52, green: 0.70, blue: 0.48),
                                  Color(red: 0.38, green: 0.58, blue: 0.38)]),
                startPoint: CGPoint(x: inner.midX, y: inner.minY + inner.height * 0.45),
                endPoint: CGPoint(x: inner.midX, y: inner.maxY)))
            // Glass sheen.
            layer.fill(polygon([CGPoint(x: inner.minX + inner.width * 0.06, y: inner.maxY),
                                CGPoint(x: inner.minX + inner.width * 0.38, y: inner.minY),
                                CGPoint(x: inner.minX + inner.width * 0.55, y: inner.minY),
                                CGPoint(x: inner.minX + inner.width * 0.23, y: inner.maxY)]),
                       with: .color(Color.white.opacity(0.10)))
        }
    }

    // MARK: Furniture

    static func rug(_ ctx: inout GraphicsContext, in rect: CGRect, item: MolibooRoomItem) {
        ctx.drawLayer { layer in
            let oval = Path(ellipseIn: rect)
            layer.clip(to: oval)
            layer.fill(Path(rect), with: .color(item.primary))
            // The pile itself: lighter where feet and light land in
            // the middle, deeper towards the rim -- wool with a
            // nap, not a disc of paint.
            layer.fill(Path(rect), with: .radialGradient(
                Gradient(colors: [Color.white.opacity(0.08), Color.white.opacity(0),
                                  Color.black.opacity(0.09)]),
                center: CGPoint(x: rect.midX, y: rect.midY - rect.height * 0.08),
                startRadius: 0, endRadius: rect.width * 0.52))
            switch item.motif {
            case "kilim":
            let rRect = rect.insetBy(dx: rect.width * 0.06, dy: rect.height * 0.08)
            ctx.fill(Path(roundedRect: rRect, cornerRadius: 6), with: .color(item.primary))
            ctx.stroke(Path(roundedRect: rRect.insetBy(dx: 4, dy: 4), cornerRadius: 4),
                       with: .color(item.secondary.opacity(0.9)), lineWidth: 2)
            // Geometric diamonds
            for i in 0..<3 {
                let cx = rRect.minX + rRect.width * (0.22 + CGFloat(i) * 0.28)
                let cy = rRect.midY
                let dw = rRect.width * 0.11
                let dh = rRect.height * 0.28
                let diamond = polygon([
                    CGPoint(x: cx, y: cy - dh), CGPoint(x: cx + dw, y: cy),
                    CGPoint(x: cx, y: cy + dh), CGPoint(x: cx - dw, y: cy)
                ])
                ctx.fill(diamond, with: .color(i == 1 ? item.accent : item.secondary))
                ctx.stroke(diamond, with: .color(item.secondary), lineWidth: 1.2)
            }
            // Woven fringe on left and right edges
            for k in 0..<7 {
                let fy = rRect.minY + rRect.height * (0.1 + CGFloat(k) * 0.13)
                for edgeX in [rRect.minX - 5, rRect.maxX] {
                    var f = Path()
                    f.move(to: CGPoint(x: edgeX, y: fy))
                    f.addLine(to: CGPoint(x: edgeX + 5, y: fy))
                    ctx.stroke(f, with: .color(item.secondary.opacity(0.9)), lineWidth: 1.4)
                }
            }
        case "starlight":
            let oval = Path(ellipseIn: rect)
            ctx.fill(oval, with: .radialGradient(
                Gradient(colors: [item.secondary, item.primary]),
                center: CGPoint(x: rect.midX, y: rect.midY),
                startRadius: 2, endRadius: rect.width * 0.55))
            ctx.stroke(Path(ellipseIn: rect.insetBy(dx: 5, dy: 4)),
                       with: .color(item.accent.opacity(0.55)), lineWidth: 1.3)
            let stars: [(CGFloat, CGFloat)] = [
                (0.28, 0.42), (0.40, 0.32), (0.52, 0.48), (0.64, 0.36), (0.74, 0.56), (0.46, 0.66)
            ]
            var lines = Path()
            for (idx, st) in stars.enumerated() {
                let pt = CGPoint(x: rect.minX + rect.width * st.0, y: rect.minY + rect.height * st.1)
                if idx == 0 { lines.move(to: pt) } else { lines.addLine(to: pt) }
                ctx.fill(ellipse(cx: pt.x, cy: pt.y, w: 3.6, h: 3.6), with: .color(item.accent))
            }
            ctx.stroke(lines, with: .color(item.accent.opacity(0.45)), lineWidth: 0.9)
        case "rings":
                for i in 1...4 {
                    let t = CGFloat(i) / 5
                    layer.stroke(Path(ellipseIn: rect.insetBy(dx: rect.width * 0.5 * t * 0.9,
                                                              dy: rect.height * 0.5 * t * 0.9)),
                                 with: .color(i.isMultiple(of: 2) ? item.accent.opacity(0.8)
                                                : item.secondary),
                                 lineWidth: 5)
                    // A hair of shade inside each ring, so the
                    // rings are grooves in the pile.
                    layer.stroke(Path(ellipseIn: rect.insetBy(dx: rect.width * 0.5 * t * 0.9 + 3,
                                                              dy: rect.height * 0.5 * t * 0.9 + 2)),
                                 with: .color(Color.black.opacity(0.06)), lineWidth: 2)
                }
            case "stripes":
                let colours = [item.primary, item.secondary, item.accent, item.secondary]
                let step = rect.width / 9
                for i in 0..<9 {
                    layer.fill(Path(CGRect(x: rect.minX + step * CGFloat(i), y: rect.minY,
                                           width: step, height: rect.height)),
                               with: .color(colours[i % colours.count]))
                    // The weave: a fine dark thread-line where one
                    // stripe hands over to the next.
                    layer.fill(Path(CGRect(x: rect.minX + step * CGFloat(i), y: rect.minY,
                                           width: 1.2, height: rect.height)),
                               with: .color(Color.black.opacity(0.08)))
                }
            case "meadow":
                // Soft shade patches first -- grass is never one
                // flat green -- then the blades and flowers.
                for (fx, fy, s) in [(0.30, 0.40, 1.0), (0.62, 0.62, 0.85), (0.78, 0.30, 0.7)] as [(CGFloat, CGFloat, CGFloat)] {
                    layer.fill(ellipse(cx: rect.minX + rect.width * fx,
                                       cy: rect.minY + rect.height * fy,
                                       w: rect.width * 0.36 * s, h: rect.height * 0.44 * s),
                               with: .color(item.secondary.opacity(0.35)))
                }
                for i in 0..<26 {
                    let x = rect.minX + rect.width * CGFloat((i * 31 + 9) % 88 + 6) / 100
                    let y = rect.minY + rect.height * CGFloat((i * 19 + 13) % 76 + 12) / 100
                    if i % 4 == 0 {
                        layer.fill(ellipse(cx: x, cy: y + 1, w: 6, h: 6),
                                   with: .color(Color.black.opacity(0.10)))
                        layer.fill(ellipse(cx: x, cy: y, w: 6, h: 6),
                                   with: .color(item.accent))
                        layer.fill(ellipse(cx: x, cy: y, w: 2.2, h: 2.2),
                                   with: .color(Color.white.opacity(0.85)))
                    } else {
                        var blade = Path()
                        blade.move(to: CGPoint(x: x, y: y + 5))
                        blade.addQuadCurve(to: CGPoint(x: x + 3, y: y - 6),
                                           control: CGPoint(x: x, y: y - 2))
                        layer.stroke(blade, with: .color(item.secondary), lineWidth: 1.8)
                    }
                }
            case "clouds":
                // Puffs on a sky: overlapping soft ellipses with
                // grey bellies, the palest at the top where the
                // light catches them.
                for (fx, fy, s) in [(0.28, 0.38, 1.0), (0.55, 0.30, 0.8), (0.74, 0.42, 0.9),
                                    (0.42, 0.58, 0.9), (0.66, 0.64, 0.75)] as [(CGFloat, CGFloat, CGFloat)] {
                    let x = rect.minX + rect.width * fx
                    let y = rect.minY + rect.height * fy
                    layer.fill(ellipse(cx: x, cy: y + rect.height * 0.07 * s,
                                       w: rect.width * 0.34 * s, h: rect.height * 0.42 * s),
                               with: .color(item.accent.opacity(0.35)))
                    layer.fill(ellipse(cx: x, cy: y, w: rect.width * 0.34 * s, h: rect.height * 0.42 * s),
                               with: .color(item.secondary.opacity(0.95)))
                    layer.fill(ellipse(cx: x - rect.width * 0.07 * s, cy: y - rect.height * 0.08 * s,
                                       w: rect.width * 0.18 * s, h: rect.height * 0.26 * s),
                               with: .color(item.secondary))
                }
            case "checks":
                // Woven checks: stripes both ways in the secondary,
                // so the crossings darken into squares by themselves,
                // and a fine thread grid over all of it -- the rug
                // is woven, and now it says so.
                let step = rect.width / 8
                for i in 0..<8 {
                    layer.fill(Path(CGRect(x: rect.minX + step * CGFloat(i), y: rect.minY,
                                           width: step / 2, height: rect.height)),
                               with: .color(item.secondary.opacity(0.5)))
                }
                let yStep = rect.height / 5
                for i in 0..<5 {
                    layer.fill(Path(CGRect(x: rect.minX, y: rect.minY + yStep * CGFloat(i),
                                           width: rect.width, height: yStep / 2)),
                               with: .color(item.secondary.opacity(0.5)))
                }
                for i in 0..<16 {
                    layer.fill(Path(CGRect(x: rect.minX + rect.width * CGFloat(i) / 16, y: rect.minY,
                                           width: 0.8, height: rect.height)),
                               with: .color(Color.black.opacity(0.045)))
                    layer.fill(Path(CGRect(x: rect.minX, y: rect.minY + rect.height * CGFloat(i) / 16,
                                           width: rect.width, height: 0.8)),
                               with: .color(Color.black.opacity(0.045)))
                }
            default: // bloom
                for i in 0..<8 {
                    let angle = CGFloat(i) * .pi / 4
                    let x = rect.midX + cos(angle) * rect.width * 0.17
                    let y = rect.midY + sin(angle) * rect.height * 0.24
                    layer.fill(ellipse(cx: x, cy: y + rect.height * 0.02,
                                       w: rect.width * 0.20, h: rect.height * 0.34),
                               with: .color(Color.black.opacity(0.06)))
                    layer.fill(ellipse(cx: x, cy: y, w: rect.width * 0.20, h: rect.height * 0.34),
                               with: .color(item.secondary.opacity(0.85)))
                    // The petal's lit fold, up its middle.
                    layer.fill(ellipse(cx: x, cy: y - rect.height * 0.05,
                                       w: rect.width * 0.09, h: rect.height * 0.18),
                               with: .color(Color.white.opacity(0.20)))
                }
                layer.fill(ellipse(cx: rect.midX, cy: rect.midY,
                                   w: rect.width * 0.16, h: rect.height * 0.30),
                           with: .radialGradient(
                            Gradient(colors: [item.accent, item.secondary]),
                            center: CGPoint(x: rect.midX - rect.width * 0.02,
                                            y: rect.midY - rect.height * 0.05),
                            startRadius: 0, endRadius: rect.width * 0.08))
                for i in 0..<7 {
                    let a = CGFloat(i) * .pi * 2 / 7
                    layer.fill(ellipse(cx: rect.midX + cos(a) * rect.width * 0.038,
                                       cy: rect.midY + sin(a) * rect.height * 0.075,
                                       w: 2.4, h: 2.4),
                               with: .color(Color.black.opacity(0.18)))
                }
            }
            // The woven border, on every rug: an outer band in the
            // secondary, a dashed stitch ring where the weaver's
            // thread turns, and a fine inner line in the accent.
            layer.stroke(Path(ellipseIn: rect.insetBy(dx: rect.width * 0.035,
                                                      dy: rect.height * 0.055)),
                         with: .color(item.secondary.opacity(0.55)),
                         lineWidth: rect.height * 0.075)
            layer.stroke(Path(ellipseIn: rect.insetBy(dx: rect.width * 0.062,
                                                      dy: rect.height * 0.095)),
                         with: .color(item.accent.opacity(0.65)),
                         style: StrokeStyle(lineWidth: 1.6, dash: [4, 3.2]))
            layer.stroke(Path(ellipseIn: rect.insetBy(dx: rect.width * 0.085,
                                                      dy: rect.height * 0.13)),
                         with: .color(item.secondary.opacity(0.5)), lineWidth: 1.4)
        }
        ctx.stroke(Path(ellipseIn: rect), with: .color(item.secondary.opacity(0.8)), lineWidth: 3)
    }

    static func bed(_ ctx: inout GraphicsContext, in rect: CGRect, item: MolibooRoomItem) {
        softShadow(&ctx, cx: rect.midX, cy: rect.maxY - rect.height * 0.04,
                   w: rect.width * 1.02, h: rect.height * 0.16)
        switch item.motif {
        case "futon":
            // Low Japanese-style quilted cotton futon with wooden slat base & plump pillows
            let slat = CGRect(x: rect.minX + rect.width * 0.04, y: rect.maxY - rect.height * 0.16,
                              width: rect.width * 0.92, height: rect.height * 0.12)
            vShade(&ctx, Path(roundedRect: slat, cornerRadius: 4), in: slat,
                   top: Color(red: 0.62, green: 0.46, blue: 0.32),
                   bottom: Color(red: 0.46, green: 0.34, blue: 0.22))
            let mat = CGRect(x: rect.minX + rect.width * 0.06, y: rect.minY + rect.height * 0.46,
                             width: rect.width * 0.88, height: rect.height * 0.40)
            vShade(&ctx, Path(roundedRect: mat, cornerRadius: 12), in: mat,
                   top: item.primary, bottom: item.primary.opacity(0.84))
            // Folded duvet cover
            let duvet = CGRect(x: mat.minX + mat.width * 0.26, y: mat.minY + mat.height * 0.06,
                               width: mat.width * 0.72, height: mat.height * 0.86)
            vShade(&ctx, Path(roundedRect: duvet, cornerRadius: 10), in: duvet,
                   top: item.secondary, bottom: item.secondary.opacity(0.78))
            // Plump bolster pillow
            let pillow = CGRect(x: mat.minX + mat.width * 0.06, y: mat.minY - mat.height * 0.22,
                                width: mat.width * 0.30, height: mat.height * 0.44)
            vShade(&ctx, Path(roundedRect: pillow, cornerRadius: 10), in: pillow,
                   top: item.accent, bottom: item.accent.opacity(0.82))
        case "rattan":
            // Arched woven cane daybed frame with linen mattress & throw pillows
            let backFrame = CGRect(x: rect.minX + rect.width * 0.04, y: rect.minY + rect.height * 0.10,
                                   width: rect.width * 0.92, height: rect.height * 0.68)
            ctx.stroke(Path(roundedRect: backFrame, cornerRadius: 16),
                       with: .color(item.primary), lineWidth: 5)
            for i in 1..<8 {
                let rx = backFrame.minX + backFrame.width * CGFloat(i) / 8.0
                var cane = Path()
                cane.move(to: CGPoint(x: rx, y: backFrame.minY + 3))
                cane.addLine(to: CGPoint(x: rx, y: backFrame.maxY - 3))
                ctx.stroke(cane, with: .color(item.primary.opacity(0.65)), lineWidth: 1.8)
            }
            let mat = CGRect(x: rect.minX + rect.width * 0.05, y: rect.minY + rect.height * 0.46,
                             width: rect.width * 0.90, height: rect.height * 0.36)
            vShade(&ctx, Path(roundedRect: mat, cornerRadius: 10), in: mat,
                   top: item.secondary, bottom: item.secondary.opacity(0.82))
            // Terracotta throw blanket draped over corner
            let blanket = CGRect(x: mat.minX + mat.width * 0.56, y: mat.minY,
                                 width: mat.width * 0.36, height: mat.height * 1.06)
            vShade(&ctx, Path(roundedRect: blanket, cornerRadius: 8), in: blanket,
                   top: item.accent, bottom: item.accent.opacity(0.80))
            // Wooden legs
            for lx in [rect.minX + rect.width * 0.10, rect.maxX - rect.width * 0.16] {
                ctx.fill(Path(roundedRect: CGRect(x: lx, y: mat.maxY - 2, width: 6, height: rect.height * 0.18), cornerRadius: 2),
                         with: .color(item.primary))
            }
        case "nest":
            // A squishy nest: shaded like a cushion that has been
            // sat in -- deep at the rim, soft light in the hollow.
            ctx.fill(ellipse(cx: rect.midX, cy: rect.minY + rect.height * 0.66,
                             w: rect.width, h: rect.height * 0.68),
                     with: .radialGradient(
                        Gradient(colors: [item.secondary.opacity(0.85), item.secondary]),
                        center: CGPoint(x: rect.midX, y: rect.minY + rect.height * 0.52),
                        startRadius: 0, endRadius: rect.width * 0.52))
            ctx.fill(ellipse(cx: rect.midX, cy: rect.minY + rect.height * 0.60,
                             w: rect.width * 0.84, h: rect.height * 0.56),
                     with: .radialGradient(
                        Gradient(colors: [item.primary, item.primary.opacity(0.82)]),
                        center: CGPoint(x: rect.midX, y: rect.minY + rect.height * 0.50),
                        startRadius: 0, endRadius: rect.width * 0.44))
            ctx.fill(ellipse(cx: rect.midX, cy: rect.minY + rect.height * 0.62,
                             w: rect.width * 0.58, h: rect.height * 0.36),
                     with: .radialGradient(
                        Gradient(colors: [Color.white.opacity(0.96), Color.white.opacity(0.82)]),
                        center: CGPoint(x: rect.midX, y: rect.minY + rect.height * 0.56),
                        startRadius: 0, endRadius: rect.width * 0.30))
            // The hollow's own soft shadow, where a sleeper presses.
            ctx.fill(ellipse(cx: rect.midX, cy: rect.minY + rect.height * 0.66,
                             w: rect.width * 0.40, h: rect.height * 0.20),
                     with: .color(Color.black.opacity(0.05)))
            // One small star cushion, tucked in -- shaded, with a
            // button at its heart.
            ctx.fill(star(cx: rect.minX + rect.width * 0.74,
                          cy: rect.minY + rect.height * 0.535, r: rect.width * 0.11),
                     with: .color(Color.black.opacity(0.08)))
            ctx.fill(star(cx: rect.minX + rect.width * 0.74,
                          cy: rect.minY + rect.height * 0.52, r: rect.width * 0.11),
                     with: .color(item.accent))
            ctx.fill(ellipse(cx: rect.minX + rect.width * 0.74,
                             cy: rect.minY + rect.height * 0.52, w: 4, h: 4),
                     with: .color(Color.black.opacity(0.18)))
        case "canopy":
            // Posts, leaf curtain, then the bed under it.
            for x in [rect.minX + rect.width * 0.05, rect.maxX - rect.width * 0.05] {
                let post = CGRect(x: x - 3, y: rect.minY, width: 6, height: rect.height * 0.94)
                ctx.fill(Path(roundedRect: post, cornerRadius: 3),
                         with: .linearGradient(
                            Gradient(colors: [Color(red: 0.60, green: 0.46, blue: 0.34),
                                              Color(red: 0.42, green: 0.31, blue: 0.22)]),
                            startPoint: CGPoint(x: post.minX, y: post.midY),
                            endPoint: CGPoint(x: post.maxX, y: post.midY)))
                ctx.fill(ellipse(cx: x, cy: rect.minY + 2, w: 8, h: 8),
                         with: .color(Color(red: 0.56, green: 0.42, blue: 0.30)))
            }
            // The leaves shade one another: each leaf lit on its
            // upper face, and the whole curtain throws a soft
            // dappled shade onto the bed below.
            for i in 0..<16 {
                let x = rect.minX + rect.width * CGFloat(i) / 15
                let y = rect.minY + rect.height * (0.05 + CGFloat((i * 13) % 10) / 90)
                ctx.fill(ellipse(cx: x, cy: y + 2, w: rect.width * 0.15, h: rect.height * 0.20),
                         with: .color(Color.black.opacity(0.06)))
                ctx.fill(ellipse(cx: x, cy: y, w: rect.width * 0.15, h: rect.height * 0.20),
                         with: .color(item.primary.opacity(i.isMultiple(of: 2) ? 0.95 : 0.78)))
                ctx.fill(ellipse(cx: x - rect.width * 0.02, cy: y - rect.height * 0.03,
                                 w: rect.width * 0.07, h: rect.height * 0.09),
                         with: .color(Color.white.opacity(0.14)))
            }
            ctx.fill(ellipse(cx: rect.midX, cy: rect.minY + rect.height * 0.56,
                             w: rect.width * 0.9, h: rect.height * 0.16),
                     with: .color(Color.black.opacity(0.05)))
            mattress(&ctx, in: CGRect(x: rect.minX + rect.width * 0.04,
                                      y: rect.minY + rect.height * 0.52,
                                      width: rect.width * 0.92, height: rect.height * 0.44),
                     quilt: item.secondary, trim: item.accent)
        case "quilt":
            headboard(&ctx, in: rect, colour: Color(red: 0.36, green: 0.30, blue: 0.46))
            mattress(&ctx, in: CGRect(x: rect.minX + rect.width * 0.06,
                                      y: rect.minY + rect.height * 0.44,
                                      width: rect.width * 0.94, height: rect.height * 0.52),
                     quilt: item.primary, trim: item.accent)
            for i in 0..<9 {
                let x = rect.minX + rect.width * (0.22 + CGFloat((i * 23) % 68) / 100)
                let y = rect.minY + rect.height * (0.56 + CGFloat((i * 11) % 30) / 100)
                // Each stitched star sits in a tiny halo, the way
                // thread catches light against deep cloth.
                ctx.fill(star(cx: x, cy: y, r: 7.5), with: .color(Color.white.opacity(0.10)))
                ctx.fill(star(cx: x, cy: y, r: 5), with: .color(item.accent))
            }
        case "hammock":
            // Two leaning posts, rope, and a sling that dips in the
            // middle the way a real hammock gives under a sleeper.
            let post = Color(red: 0.50, green: 0.38, blue: 0.28)
            for (topX, baseX) in [(rect.minX + rect.width * 0.10, rect.minX + rect.width * 0.03),
                                  (rect.maxX - rect.width * 0.10, rect.maxX - rect.width * 0.03)] {
                var leg = Path()
                leg.move(to: CGPoint(x: topX, y: rect.minY + rect.height * 0.06))
                leg.addLine(to: CGPoint(x: baseX, y: rect.maxY - rect.height * 0.04))
                ctx.stroke(leg, with: .color(post),
                           style: StrokeStyle(lineWidth: 6, lineCap: .round))
            }
            let left = CGPoint(x: rect.minX + rect.width * 0.10, y: rect.minY + rect.height * 0.16)
            let right = CGPoint(x: rect.maxX - rect.width * 0.10, y: rect.minY + rect.height * 0.16)
            var ropes = Path()
            ropes.move(to: left)
            ropes.addLine(to: CGPoint(x: rect.minX + rect.width * 0.24, y: rect.minY + rect.height * 0.40))
            ropes.move(to: right)
            ropes.addLine(to: CGPoint(x: rect.maxX - rect.width * 0.24, y: rect.minY + rect.height * 0.40))
            ctx.stroke(ropes, with: .color(item.accent), lineWidth: 2.4)
            // The ropes are twisted fibre: a fine light strand
            // wound alongside the main one.
            ctx.stroke(ropes, with: .color(Color.white.opacity(0.25)), lineWidth: 0.9)
            var sling = Path()
            sling.move(to: CGPoint(x: rect.minX + rect.width * 0.24, y: rect.minY + rect.height * 0.40))
            sling.addQuadCurve(to: CGPoint(x: rect.maxX - rect.width * 0.24, y: rect.minY + rect.height * 0.40),
                               control: CGPoint(x: rect.midX, y: rect.minY + rect.height * 0.78))
            sling.addQuadCurve(to: CGPoint(x: rect.minX + rect.width * 0.24, y: rect.minY + rect.height * 0.40),
                               control: CGPoint(x: rect.midX, y: rect.minY + rect.height * 0.52))
            sling.closeSubpath()
            // Woven sling: shaded along its dip, with stripes
            // running across the weave and a soft hollow where a
            // sleeper's weight would settle.
            ctx.drawLayer { layer in
                layer.clip(to: sling)
                let slingBounds = CGRect(x: rect.minX + rect.width * 0.24,
                                         y: rect.minY + rect.height * 0.40,
                                         width: rect.width * 0.52, height: rect.height * 0.26)
                layer.fill(sling, with: .linearGradient(
                    Gradient(colors: [item.secondary, item.secondary.opacity(0.78)]),
                    startPoint: CGPoint(x: rect.midX, y: slingBounds.minY),
                    endPoint: CGPoint(x: rect.midX, y: slingBounds.maxY)))
                for i in 0..<5 {
                    let fx = slingBounds.minX + slingBounds.width * CGFloat(i) / 4
                    layer.fill(Path(CGRect(x: fx - 2.5, y: slingBounds.minY,
                                           width: 5, height: slingBounds.height)),
                               with: .color(item.accent.opacity(0.28)))
                }
                layer.fill(ellipse(cx: rect.midX, cy: rect.minY + rect.height * 0.60,
                                   w: rect.width * 0.30, h: rect.height * 0.10),
                           with: .color(Color.black.opacity(0.07)))
                layer.fill(ellipse(cx: rect.midX, cy: rect.minY + rect.height * 0.47,
                                   w: rect.width * 0.34, h: rect.height * 0.07),
                           with: .color(Color.white.opacity(0.12)))
            }
            let cushionRect = CGRect(x: rect.minX + rect.width * 0.16,
                                     y: rect.minY + rect.height * 0.34,
                                     width: rect.width * 0.22, height: rect.height * 0.22)
            ctx.fill(Path(roundedRect: cushionRect, cornerRadius: 9),
                     with: .radialGradient(
                        Gradient(colors: [Color.white, Color(red: 0.90, green: 0.89, blue: 0.87)]),
                        center: CGPoint(x: cushionRect.minX + cushionRect.width * 0.38,
                                        y: cushionRect.minY + cushionRect.height * 0.34),
                        startRadius: 0, endRadius: cushionRect.width * 0.8))
            ctx.stroke(Path(roundedRect: cushionRect.insetBy(dx: 3, dy: 3), cornerRadius: 7),
                       with: .color(Color.black.opacity(0.08)),
                       style: StrokeStyle(lineWidth: 1, dash: [3.5, 2.6]))
            ctx.fill(star(cx: rect.maxX - rect.width * 0.30, cy: rect.minY + rect.height * 0.50,
                          r: rect.width * 0.07),
                     with: .color(item.accent))
        case "loft":
            // Posts, a ladder, the bed up top and a cushion corner
            // underneath, because the space under a loft is a den.
            // The timber is shaded round, the den cushion plump.
            let wood = item.primary
            for x in [rect.minX + rect.width * 0.05, rect.maxX - rect.width * 0.05] {
                let post = CGRect(x: x - 3.5, y: rect.minY + rect.height * 0.04,
                                  width: 7, height: rect.height * 0.92)
                ctx.fill(Path(roundedRect: post, cornerRadius: 3.5),
                         with: .linearGradient(
                            Gradient(colors: [wood.opacity(0.75), wood, wood.opacity(0.8)]),
                            startPoint: CGPoint(x: post.minX, y: post.midY),
                            endPoint: CGPoint(x: post.maxX, y: post.midY)))
            }
            mattress(&ctx, in: CGRect(x: rect.minX + rect.width * 0.03,
                                      y: rect.minY,
                                      width: rect.width * 0.94, height: rect.height * 0.42),
                     quilt: item.secondary, trim: item.accent)
            for i in 0..<3 {
                let y = rect.minY + rect.height * (0.52 + CGFloat(i) * 0.15)
                let rung = CGRect(x: rect.maxX - rect.width * 0.24, y: y,
                                  width: rect.width * 0.16, height: 5)
                vShade(&ctx, Path(roundedRect: rung, cornerRadius: 2.5), in: rung,
                       top: wood.opacity(0.85), bottom: wood.opacity(0.65))
            }
            // The den sits in the loft's own shade.
            ctx.fill(ellipse(cx: rect.minX + rect.width * 0.36, cy: rect.minY + rect.height * 0.80,
                             w: rect.width * 0.62, h: rect.height * 0.30),
                     with: .color(Color.black.opacity(0.05)))
            let den = CGRect(x: rect.minX + rect.width * 0.10,
                             y: rect.minY + rect.height * 0.72,
                             width: rect.width * 0.52, height: rect.height * 0.22)
            vShade(&ctx, Path(roundedRect: den, cornerRadius: 10), in: den,
                   top: item.accent.opacity(0.9), bottom: item.accent.opacity(0.68))
            ctx.stroke(Path(roundedRect: den.insetBy(dx: 3.5, dy: 3.5), cornerRadius: 8),
                       with: .color(Color.black.opacity(0.08)),
                       style: StrokeStyle(lineWidth: 1.1, dash: [3.5, 2.6]))
            let denPillow = CGRect(x: rect.minX + rect.width * 0.14,
                                   y: rect.minY + rect.height * 0.66,
                                   width: rect.width * 0.20, height: rect.height * 0.14)
            ctx.fill(Path(roundedRect: denPillow, cornerRadius: 7),
                     with: .radialGradient(
                        Gradient(colors: [Color.white, Color(red: 0.90, green: 0.89, blue: 0.87)]),
                        center: CGPoint(x: denPillow.minX + denPillow.width * 0.38,
                                        y: denPillow.minY + denPillow.height * 0.34),
                        startRadius: 0, endRadius: denPillow.width * 0.8))
        default: // daybed
            headboard(&ctx, in: rect, colour: item.primary)
            mattress(&ctx, in: CGRect(x: rect.minX + rect.width * 0.06,
                                      y: rect.minY + rect.height * 0.44,
                                      width: rect.width * 0.94, height: rect.height * 0.52),
                     quilt: item.secondary, trim: item.accent)
            // Patchwork squares on the quilt's front, each one a
            // shaded scrap of cloth with its stitch line, the way
            // a real patchwork is pieces sewn, not colours pasted.
            let front = CGRect(x: rect.minX + rect.width * 0.30,
                               y: rect.minY + rect.height * 0.66,
                               width: rect.width * 0.66, height: rect.height * 0.24)
            let colours = [item.accent, Color(red: 0.88, green: 0.62, blue: 0.58),
                           Color(red: 0.94, green: 0.88, blue: 0.74), item.secondary]
            for i in 0..<6 {
                let patch = CGRect(x: front.minX + front.width * CGFloat(i) / 6,
                                   y: front.minY, width: front.width / 6 - 2,
                                   height: front.height)
                vShade(&ctx, Path(patch), in: patch,
                       top: colours[i % colours.count],
                       bottom: colours[i % colours.count].opacity(0.78))
                ctx.stroke(Path(patch.insetBy(dx: 1.6, dy: 1.6)),
                           with: .color(Color.white.opacity(0.22)),
                           style: StrokeStyle(lineWidth: 0.9, dash: [3, 2.4]))
            }
        }
    }

    private static func headboard(_ ctx: inout GraphicsContext, in rect: CGRect, colour: Color) {
        // A panelled headboard: shaded wood, an inset panel with
        // its own light and shade, and a rounded finial on top.
        let board = CGRect(x: rect.minX, y: rect.minY + rect.height * 0.10,
                           width: rect.width * 0.13, height: rect.height * 0.80)
        vShade(&ctx, Path(roundedRect: board, cornerRadius: rect.width * 0.06), in: board,
               top: colour, bottom: colour.opacity(0.72))
        let panel = board.insetBy(dx: board.width * 0.18, dy: board.height * 0.10)
        ctx.fill(Path(roundedRect: panel, cornerRadius: rect.width * 0.035),
                 with: .color(Color.black.opacity(0.14)))
        ctx.fill(Path(roundedRect: panel.insetBy(dx: 1.5, dy: 1.5), cornerRadius: rect.width * 0.03),
                 with: .color(colour.opacity(0.85)))
        ctx.fill(ellipse(cx: rect.minX + rect.width * 0.065, cy: rect.minY + rect.height * 0.08,
                         w: rect.width * 0.10, h: rect.width * 0.10),
                 with: .radialGradient(
                    Gradient(colors: [colour, colour.opacity(0.7)]),
                    center: CGPoint(x: rect.minX + rect.width * 0.045,
                                    y: rect.minY + rect.height * 0.055),
                    startRadius: 0, endRadius: rect.width * 0.055))
    }

    private static func mattress(_ ctx: inout GraphicsContext, in rect: CGRect,
                                 quilt: Color, trim: Color) {
        // Legs, base, mattress, quilt folded back, one pillow --
        // every layer shaded, the quilt stitched in diamonds, the
        // pillow plump with a seam and a shadow where it lands.
        for x in [rect.minX + rect.width * 0.05, rect.maxX - rect.width * 0.05] {
            let leg = CGRect(x: x - 3, y: rect.maxY - rect.height * 0.14,
                             width: 6, height: rect.height * 0.16)
            vShade(&ctx, Path(leg), in: leg,
                   top: Color(red: 0.52, green: 0.38, blue: 0.26),
                   bottom: Color(red: 0.36, green: 0.25, blue: 0.17))
        }
        let bodyRect = CGRect(x: rect.minX, y: rect.minY + rect.height * 0.30,
                              width: rect.width, height: rect.height * 0.62)
        vShade(&ctx, Path(roundedRect: bodyRect, cornerRadius: 12), in: bodyRect,
               top: quilt, bottom: quilt.opacity(0.78))
        // Diamond stitching on the quilt's body.
        ctx.drawLayer { layer in
            layer.clip(to: Path(roundedRect: bodyRect, cornerRadius: 12))
            let step = rect.width / 5.5
            var diamonds = Path()
            var x = bodyRect.minX - bodyRect.height
            while x < bodyRect.maxX + bodyRect.height {
                diamonds.move(to: CGPoint(x: x, y: bodyRect.maxY))
                diamonds.addLine(to: CGPoint(x: x + bodyRect.height, y: bodyRect.minY))
                diamonds.move(to: CGPoint(x: x, y: bodyRect.minY))
                diamonds.addLine(to: CGPoint(x: x + bodyRect.height, y: bodyRect.maxY))
                x += step
            }
            layer.stroke(diamonds, with: .color(Color.black.opacity(0.07)), lineWidth: 1.6)
            layer.stroke(diamonds, with: .color(Color.white.opacity(0.10)), lineWidth: 0.8)
        }
        let sheetRect = CGRect(x: rect.minX, y: rect.minY + rect.height * 0.12,
                               width: rect.width, height: rect.height * 0.30)
        vShade(&ctx, Path(roundedRect: sheetRect, cornerRadius: 12), in: sheetRect,
               top: Color.white.opacity(0.97), bottom: Color(red: 0.90, green: 0.89, blue: 0.87))
        let foldRect = CGRect(x: rect.minX + rect.width * 0.26,
                              y: rect.minY + rect.height * 0.16,
                              width: rect.width * 0.74, height: rect.height * 0.30)
        vShade(&ctx, Path(roundedRect: foldRect, cornerRadius: 12), in: foldRect,
               top: quilt.opacity(0.92), bottom: quilt.opacity(0.80))
        // The fold's underside shadow, where it turns back.
        ctx.fill(Path(CGRect(x: foldRect.minX, y: foldRect.minY,
                             width: 7, height: foldRect.height)),
                 with: .linearGradient(
                    Gradient(colors: [Color.black.opacity(0.13), Color.black.opacity(0)]),
                    startPoint: CGPoint(x: foldRect.minX, y: foldRect.midY),
                    endPoint: CGPoint(x: foldRect.minX + 7, y: foldRect.midY)))
        ctx.fill(Path(CGRect(x: rect.minX + rect.width * 0.26,
                             y: rect.minY + rect.height * 0.16,
                             width: 5, height: rect.height * 0.30)),
                 with: .color(trim))
        // The pillow: plump, seamed, and casting a soft shadow on
        // the sheet it rests on.
        softShadow(&ctx, cx: rect.minX + rect.width * 0.155, cy: rect.minY + rect.height * 0.315,
                   w: rect.width * 0.24, h: rect.height * 0.07, strength: 0.12)
        let pillow = CGRect(x: rect.minX + rect.width * 0.03, y: rect.minY,
                            width: rect.width * 0.24, height: rect.height * 0.30)
        ctx.fill(Path(roundedRect: pillow, cornerRadius: 10),
                 with: .radialGradient(
                    Gradient(colors: [Color.white, Color(red: 0.91, green: 0.90, blue: 0.88)]),
                    center: CGPoint(x: pillow.minX + pillow.width * 0.38,
                                    y: pillow.minY + pillow.height * 0.34),
                    startRadius: 0, endRadius: pillow.width * 0.75))
        ctx.stroke(Path(roundedRect: pillow.insetBy(dx: 3.5, dy: 3.5), cornerRadius: 8),
                   with: .color(Color.black.opacity(0.08)),
                   style: StrokeStyle(lineWidth: 1.1, dash: [3.5, 2.6]))
    }

    static func seat(_ ctx: inout GraphicsContext, in rect: CGRect, item: MolibooRoomItem) {
        softShadow(&ctx, cx: rect.midX, cy: rect.maxY - rect.height * 0.04,
                   w: rect.width * 1.02, h: rect.height * 0.16)
        switch item.motif {
        case "beanbag":
            // Plump velvet pouf beanbag with stitched seam & top dimple
            var bag = Path()
            bag.move(to: CGPoint(x: rect.minX + rect.width * 0.12, y: rect.maxY - rect.height * 0.08))
            bag.addQuadCurve(to: CGPoint(x: rect.midX, y: rect.minY + rect.height * 0.16),
                             control: CGPoint(x: rect.minX + rect.width * 0.04, y: rect.minY + rect.height * 0.28))
            bag.addQuadCurve(to: CGPoint(x: rect.maxX - rect.width * 0.12, y: rect.maxY - rect.height * 0.08),
                             control: CGPoint(x: rect.maxX - rect.width * 0.04, y: rect.minY + rect.height * 0.28))
            bag.addQuadCurve(to: CGPoint(x: rect.minX + rect.width * 0.12, y: rect.maxY - rect.height * 0.08),
                             control: CGPoint(x: rect.midX, y: rect.maxY + rect.height * 0.04))
            bag.closeSubpath()
            vShade(&ctx, bag, in: rect, top: item.primary, bottom: item.secondary)
            var seam = Path()
            seam.move(to: CGPoint(x: rect.midX, y: rect.minY + rect.height * 0.19))
            seam.addQuadCurve(to: CGPoint(x: rect.midX - rect.width * 0.10, y: rect.maxY - rect.height * 0.08),
                              control: CGPoint(x: rect.midX - rect.width * 0.18, y: rect.midY))
            ctx.stroke(seam, with: .color(Color.white.opacity(0.22)), lineWidth: 1.5)
            // Soft throw pillow leaning against beanbag
            let pill = CGRect(x: rect.midX - rect.width * 0.14, y: rect.midY - rect.height * 0.06,
                              width: rect.width * 0.28, height: rect.height * 0.24)
            vShade(&ctx, Path(roundedRect: pill, cornerRadius: 8), in: pill,
                   top: item.accent, bottom: item.accent.opacity(0.8))
        case "egg":
            // Woven rattan hanging egg chair on a curved dark stand
            let base = CGRect(x: rect.minX + rect.width * 0.20, y: rect.maxY - rect.height * 0.12,
                              width: rect.width * 0.60, height: rect.height * 0.08)
            ctx.fill(Path(ellipseIn: base), with: .color(Color(red: 0.26, green: 0.24, blue: 0.22)))
            var stand = Path()
            stand.move(to: CGPoint(x: rect.maxX - rect.width * 0.22, y: base.midY))
            stand.addQuadCurve(to: CGPoint(x: rect.midX, y: rect.minY + rect.height * 0.06),
                               control: CGPoint(x: rect.maxX - rect.width * 0.06, y: rect.minY + rect.height * 0.14))
            ctx.stroke(stand, with: .color(Color(red: 0.30, green: 0.28, blue: 0.26)), lineWidth: 3.5)
            let basket = CGRect(x: rect.minX + rect.width * 0.16, y: rect.minY + rect.height * 0.16,
                                width: rect.width * 0.64, height: rect.height * 0.68)
            vShade(&ctx, Path(ellipseIn: basket), in: basket, top: item.primary, bottom: item.primary.opacity(0.75))
            ctx.stroke(Path(ellipseIn: basket), with: .color(item.primary.opacity(0.95)), lineWidth: 3)
            let inner = basket.insetBy(dx: basket.width * 0.14, dy: basket.height * 0.12)
            vShade(&ctx, Path(ellipseIn: inner), in: inner, top: item.secondary, bottom: item.secondary.opacity(0.85))
            let seatCush = CGRect(x: inner.minX + inner.width * 0.06, y: inner.midY,
                                  width: inner.width * 0.88, height: inner.height * 0.44)
            vShade(&ctx, Path(roundedRect: seatCush, cornerRadius: 10), in: seatCush,
                   top: item.accent, bottom: item.accent.opacity(0.8))
        case "cushions":
            let cushions: [(CGFloat, CGFloat, CGFloat, Color)] = [
                (0.06, 0.62, 0.52, item.primary), (0.46, 0.66, 0.50, item.secondary),
                (0.24, 0.40, 0.50, item.accent), (0.36, 0.16, 0.38, item.primary),
            ]
            for (x, y, w, colour) in cushions {
                let cRect = CGRect(x: rect.minX + rect.width * x,
                                   y: rect.minY + rect.height * y,
                                   width: rect.width * w,
                                   height: rect.height * 0.30)
                // Each cushion throws a soft shade onto whatever
                // it leans on, then sits plump: lit crown, shaded
                // foot, a stitched seam and a button pulled in.
                softShadow(&ctx, cx: cRect.midX, cy: cRect.maxY + 1.5,
                           w: cRect.width * 0.9, h: cRect.height * 0.22, strength: 0.10)
                ctx.fill(Path(roundedRect: cRect, cornerRadius: rect.height * 0.15),
                         with: .radialGradient(
                            Gradient(colors: [colour.opacity(0.82), colour]),
                            center: CGPoint(x: cRect.minX + cRect.width * 0.38,
                                            y: cRect.minY + cRect.height * 0.30),
                            startRadius: 0, endRadius: cRect.width * 0.75))
                ctx.stroke(Path(roundedRect: cRect.insetBy(dx: 3.5, dy: 3.5),
                                cornerRadius: rect.height * 0.11),
                           with: .color(Color.black.opacity(0.09)),
                           style: StrokeStyle(lineWidth: 1.1, dash: [3.5, 2.6]))
                ctx.fill(ellipse(cx: cRect.midX, cy: cRect.midY, w: 6.5, h: 6.5),
                         with: .color(Color.black.opacity(0.20)))
                ctx.fill(ellipse(cx: cRect.midX - 1, cy: cRect.midY - 1, w: 2.4, h: 2.4),
                         with: .color(Color.white.opacity(0.35)))
            }
        case "sofa":
            sofaBody(&ctx, in: rect, item: item, seats: 2, backHeight: 0.46)
        case "reading":
            sofaBody(&ctx, in: CGRect(x: rect.minX + rect.width * 0.16, y: rect.minY,
                                      width: rect.width * 0.68, height: rect.height),
                     item: item, seats: 1, backHeight: 0.72)
        case "rocker":
            // A wooden chair on two curved rails: the chair from the
            // seat family, the rockers drawn as one sweep each side.
            sofaBody(&ctx, in: CGRect(x: rect.minX + rect.width * 0.18,
                                      y: rect.minY,
                                      width: rect.width * 0.64, height: rect.height * 0.86),
                     item: item, seats: 1, backHeight: 0.62)
            let rail = Color(red: 0.44, green: 0.32, blue: 0.22)
            for inset in [rect.width * 0.16, rect.width * 0.30] {
                var arc = Path()
                arc.move(to: CGPoint(x: rect.minX + inset * 0.4, y: rect.maxY - rect.height * 0.05))
                arc.addQuadCurve(to: CGPoint(x: rect.maxX - inset * 0.4, y: rect.maxY - rect.height * 0.05),
                                 control: CGPoint(x: rect.midX, y: rect.maxY + rect.height * 0.05))
                ctx.stroke(arc, with: .color(rail),
                           style: StrokeStyle(lineWidth: 5, lineCap: .round))
                // The rail's polished top edge.
                var arcLight = Path()
                arcLight.move(to: CGPoint(x: rect.minX + inset * 0.4, y: rect.maxY - rect.height * 0.05 - 1.8))
                arcLight.addQuadCurve(to: CGPoint(x: rect.maxX - inset * 0.4, y: rect.maxY - rect.height * 0.05 - 1.8),
                                      control: CGPoint(x: rect.midX, y: rect.maxY + rect.height * 0.05 - 1.8))
                ctx.stroke(arcLight, with: .color(Color.white.opacity(0.20)),
                           style: StrokeStyle(lineWidth: 1.4, lineCap: .round))
            }
        case "bench":
            // A low, long bench: a slatted wooden seat with light
            // on its top edges, cushions to lean on, short legs, a
            // shelf below -- joinery, shaded like joinery.
            for x in [rect.minX + rect.width * 0.08, rect.maxX - rect.width * 0.08] {
                let leg = CGRect(x: x - 3, y: rect.maxY - rect.height * 0.16,
                                 width: 6, height: rect.height * 0.16)
                vShade(&ctx, Path(leg), in: leg,
                       top: Color(red: 0.52, green: 0.38, blue: 0.26),
                       bottom: Color(red: 0.36, green: 0.25, blue: 0.17))
            }
            let seatBoard = CGRect(x: rect.minX + rect.width * 0.03,
                                   y: rect.minY + rect.height * 0.58,
                                   width: rect.width * 0.94, height: rect.height * 0.16)
            vShade(&ctx, Path(roundedRect: seatBoard, cornerRadius: 7), in: seatBoard,
                   top: item.primary.opacity(0.85), bottom: item.primary)
            // Slat grooves across the seat board.
            for i in 1..<4 {
                let gx = seatBoard.minX + seatBoard.width * CGFloat(i) / 4
                ctx.fill(Path(CGRect(x: gx - 1, y: seatBoard.minY + 2,
                                     width: 2, height: seatBoard.height - 4)),
                         with: .color(Color.black.opacity(0.10)))
                ctx.fill(Path(CGRect(x: gx + 1, y: seatBoard.minY + 2,
                                     width: 1.2, height: seatBoard.height - 4)),
                         with: .color(Color.white.opacity(0.12)))
            }
            let cushionRect = CGRect(x: rect.minX, y: rect.minY + rect.height * 0.30,
                                     width: rect.width, height: rect.height * 0.32)
            ctx.fill(Path(roundedRect: cushionRect, cornerRadius: 13),
                     with: .radialGradient(
                        Gradient(colors: [item.secondary.opacity(0.82), item.secondary]),
                        center: CGPoint(x: cushionRect.minX + cushionRect.width * 0.38,
                                        y: cushionRect.minY + cushionRect.height * 0.30),
                        startRadius: 0, endRadius: cushionRect.width * 0.6))
            ctx.stroke(Path(roundedRect: cushionRect.insetBy(dx: 3.5, dy: 3.5), cornerRadius: 10),
                       with: .color(Color.black.opacity(0.08)),
                       style: StrokeStyle(lineWidth: 1.1, dash: [3.5, 2.6]))
            ctx.fill(Path(roundedRect: CGRect(x: rect.minX + rect.width * 0.06,
                                              y: rect.minY + rect.height * 0.08,
                                              width: rect.width * 0.40, height: rect.height * 0.30),
                          cornerRadius: 11),
                     with: .color(item.secondary.opacity(0.85)))
            let leanRect = CGRect(x: rect.minX + rect.width * 0.58,
                                  y: rect.minY + rect.height * 0.14,
                                  width: rect.width * 0.30, height: rect.height * 0.26)
            ctx.fill(Path(roundedRect: leanRect, cornerRadius: 10),
                     with: .radialGradient(
                        Gradient(colors: [item.accent.opacity(0.82), item.accent]),
                        center: CGPoint(x: leanRect.minX + leanRect.width * 0.38,
                                        y: leanRect.minY + leanRect.height * 0.30),
                        startRadius: 0, endRadius: leanRect.width * 0.8))
            ctx.stroke(Path(roundedRect: leanRect.insetBy(dx: 3, dy: 3), cornerRadius: 8),
                       with: .color(Color.black.opacity(0.08)),
                       style: StrokeStyle(lineWidth: 1, dash: [3.5, 2.6]))
        default: // pebble chair
            sofaBody(&ctx, in: CGRect(x: rect.minX + rect.width * 0.14,
                                      y: rect.minY + rect.height * 0.14,
                                      width: rect.width * 0.72, height: rect.height * 0.86),
                     item: item, seats: 1, backHeight: 0.52)
        }
    }

    private static func sofaBody(_ ctx: inout GraphicsContext, in rect: CGRect,
                                 item: MolibooRoomItem, seats: Int, backHeight: CGFloat) {
        // A fabric sofa, shaded like fabric over padding: the
        // back lit at its crown and settling into shade, cushions
        // seamed and buttoned, arms rounded with light on top and
        // shade inside, the seat plump between them.
        for x in [rect.minX + rect.width * 0.08, rect.maxX - rect.width * 0.08] {
            let leg = CGRect(x: x - 3, y: rect.maxY - rect.height * 0.10,
                             width: 6, height: rect.height * 0.12)
            vShade(&ctx, Path(leg), in: leg,
                   top: Color(red: 0.52, green: 0.38, blue: 0.26),
                   bottom: Color(red: 0.36, green: 0.25, blue: 0.17))
        }
        let backRect = CGRect(x: rect.minX + rect.width * 0.06, y: rect.minY,
                              width: rect.width * 0.88,
                              height: rect.height * (backHeight + 0.24))
        vShade(&ctx, Path(roundedRect: backRect, cornerRadius: rect.width * 0.16), in: backRect,
               top: item.secondary.opacity(0.85), bottom: item.secondary)
        // Back cushions.
        let cushionW = rect.width * 0.80 / CGFloat(seats)
        for i in 0..<seats {
            let cRect = CGRect(x: rect.minX + rect.width * 0.10 + cushionW * CGFloat(i) + 3,
                               y: rect.minY + rect.height * 0.07,
                               width: cushionW - 6, height: rect.height * backHeight)
            ctx.fill(Path(roundedRect: cRect, cornerRadius: 14),
                     with: .radialGradient(
                        Gradient(colors: [item.primary.opacity(0.80), item.primary]),
                        center: CGPoint(x: cRect.minX + cRect.width * 0.38,
                                        y: cRect.minY + cRect.height * 0.30),
                        startRadius: 0, endRadius: cRect.width * 0.8))
            ctx.stroke(Path(roundedRect: cRect.insetBy(dx: 3.5, dy: 3.5), cornerRadius: 11),
                       with: .color(Color.black.opacity(0.08)),
                       style: StrokeStyle(lineWidth: 1.1, dash: [3.5, 2.6]))
            // The button, pulled in: a dimple of shade with a
            // hair of light at its lower rim.
            ctx.fill(ellipse(cx: cRect.midX, cy: cRect.midY, w: 6, h: 6),
                     with: .color(Color.black.opacity(0.18)))
            ctx.fill(ellipse(cx: cRect.midX, cy: cRect.midY + 2.6, w: 3.4, h: 1.8),
                     with: .color(Color.white.opacity(0.22)))
        }
        // Arms and the seat itself.
        for (index, x) in [rect.minX, rect.maxX - rect.width * 0.17].enumerated() {
            let arm = CGRect(x: x, y: rect.minY + rect.height * 0.38,
                             width: rect.width * 0.17, height: rect.height * 0.54)
            vShade(&ctx, Path(roundedRect: arm, cornerRadius: rect.width * 0.085), in: arm,
                   top: item.secondary.opacity(0.82), bottom: item.secondary)
            // Shade where the arm meets the seat.
            let innerX = index == 0 ? arm.maxX - 5 : arm.minX
            ctx.fill(Path(CGRect(x: innerX, y: arm.minY + arm.height * 0.18,
                                 width: 5, height: arm.height * 0.72)),
                     with: .color(Color.black.opacity(0.07)))
            // The rolled top catches the light.
            ctx.fill(ellipse(cx: arm.midX, cy: arm.minY + arm.height * 0.07,
                             w: arm.width * 0.66, h: arm.height * 0.10),
                     with: .color(Color.white.opacity(0.13)))
        }
        let seatRect = CGRect(x: rect.minX + rect.width * 0.10,
                              y: rect.minY + rect.height * 0.60,
                              width: rect.width * 0.80, height: rect.height * 0.24)
        vShade(&ctx, Path(roundedRect: seatRect, cornerRadius: 12), in: seatRect,
               top: item.primary.opacity(0.85), bottom: item.primary)
        // The seat's front piping.
        ctx.stroke(Path(roundedRect: seatRect.insetBy(dx: 2, dy: 2), cornerRadius: 10),
                   with: .color(Color.black.opacity(0.07)), lineWidth: 1.2)
        let baseRect = CGRect(x: rect.minX + rect.width * 0.06,
                              y: rect.minY + rect.height * 0.80,
                              width: rect.width * 0.88, height: rect.height * 0.14)
        vShade(&ctx, Path(roundedRect: baseRect, cornerRadius: 8), in: baseRect,
               top: item.secondary, bottom: item.secondary.opacity(0.78))
        // One cushion in the accent, leaning where a being would:
        // it shades the seat beneath it before it sits down.
        softShadow(&ctx, cx: rect.minX + rect.width * 0.28, cy: rect.minY + rect.height * 0.715,
                   w: rect.width * 0.24, h: rect.height * 0.05, strength: 0.12)
        let accentRect = CGRect(x: rect.minX + rect.width * 0.16,
                                y: rect.minY + rect.height * 0.44,
                                width: rect.width * 0.24, height: rect.height * 0.26)
        ctx.fill(Path(roundedRect: accentRect, cornerRadius: 9),
                 with: .radialGradient(
                    Gradient(colors: [item.accent.opacity(0.82), item.accent]),
                    center: CGPoint(x: accentRect.minX + accentRect.width * 0.38,
                                    y: accentRect.minY + accentRect.height * 0.30),
                    startRadius: 0, endRadius: accentRect.width * 0.8))
        ctx.stroke(Path(roundedRect: accentRect.insetBy(dx: 3, dy: 3), cornerRadius: 7),
                   with: .color(Color.black.opacity(0.08)),
                   style: StrokeStyle(lineWidth: 1, dash: [3.5, 2.6]))
    }

    static func lamp(_ ctx: inout GraphicsContext, in rect: CGRect,
                     item: MolibooRoomItem, lit: Bool) {
        softShadow(&ctx, cx: rect.midX, cy: rect.maxY - 3, w: rect.width * 0.6, h: 8,
                   strength: 0.14)
        switch item.motif {
        case "stained":
            // Tiffany-style jewel stained-glass floor lamp
            let cx = rect.midX
            let base = CGRect(x: cx - rect.width * 0.24, y: rect.maxY - rect.height * 0.08,
                              width: rect.width * 0.48, height: rect.height * 0.06)
            ctx.fill(Path(ellipseIn: base), with: .color(item.secondary))
            var stem = Path()
            stem.move(to: CGPoint(x: cx, y: base.minY))
            stem.addLine(to: CGPoint(x: cx, y: rect.minY + rect.height * 0.34))
            ctx.stroke(stem, with: .color(item.secondary), lineWidth: 3.4)
            if lit {
                glow(&ctx, cx: cx, cy: rect.minY + rect.height * 0.30,
                     w: rect.width * 1.4, h: rect.height * 0.48,
                     colour: item.accent, strength: 0.55)
            }
            let shadeRect = CGRect(x: cx - rect.width * 0.36, y: rect.minY + rect.height * 0.14,
                                   width: rect.width * 0.72, height: rect.height * 0.26)
            var shade = Path()
            shade.move(to: CGPoint(x: shadeRect.minX, y: shadeRect.maxY))
            shade.addQuadCurve(to: CGPoint(x: shadeRect.maxX, y: shadeRect.maxY),
                               control: CGPoint(x: shadeRect.midX, y: shadeRect.minY - shadeRect.height * 0.45))
            shade.closeSubpath()
            vShade(&ctx, shade, in: shadeRect, top: item.primary, bottom: item.accent)
            ctx.stroke(shade, with: .color(item.secondary), lineWidth: 1.8)
            for frac in [0.28, 0.50, 0.72] {
                var rib = Path()
                rib.move(to: CGPoint(x: shadeRect.midX, y: shadeRect.minY + shadeRect.height * 0.06))
                rib.addLine(to: CGPoint(x: shadeRect.minX + shadeRect.width * frac, y: shadeRect.maxY))
                ctx.stroke(rib, with: .color(item.secondary.opacity(0.8)), lineWidth: 1.2)
            }
        case "fairy":
            // Draped warm string lights with glowing bulbs
            var wire = Path()
            wire.move(to: CGPoint(x: rect.minX, y: rect.minY + rect.height * 0.22))
            wire.addQuadCurve(to: CGPoint(x: rect.midX, y: rect.minY + rect.height * 0.26),
                              control: CGPoint(x: rect.minX + rect.width * 0.25, y: rect.maxY - rect.height * 0.16))
            wire.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY + rect.height * 0.22),
                              control: CGPoint(x: rect.minX + rect.width * 0.75, y: rect.maxY - rect.height * 0.16))
            ctx.stroke(wire, with: .color(item.secondary.opacity(0.7)), lineWidth: 1.4)
            let count = 9
            for i in 0..<count {
                let t = CGFloat(i) / CGFloat(count - 1)
                let bx = rect.minX + rect.width * (0.06 + t * 0.88)
                let sag = sin(t * .pi * 2)
                let by = rect.minY + rect.height * (0.30 + abs(sag) * 0.36)
                if lit {
                    glow(&ctx, cx: bx, cy: by, w: 22, h: 22, colour: item.accent, strength: 0.65)
                }
                ctx.fill(ellipse(cx: bx, cy: by, w: 6, h: 7),
                         with: .color(lit ? item.primary : item.primary.opacity(0.85)))
            }
        case "arc":
            // A metal arc: a weighted base, the stem shaded round
            // with a highlight running along it, and a dome shade
            // that is lit metal outside and warm light inside.
            let baseRect = CGRect(x: rect.maxX - rect.width * 0.36, y: rect.maxY - 9,
                                  width: rect.width * 0.36, height: 9)
            vShade(&ctx, Path(ellipseIn: baseRect), in: baseRect,
                   top: item.secondary.opacity(0.85), bottom: item.secondary)
            var arc = Path()
            arc.move(to: CGPoint(x: rect.maxX - rect.width * 0.18, y: rect.maxY - 6))
            arc.addQuadCurve(to: CGPoint(x: rect.minX + rect.width * 0.24, y: rect.minY + rect.height * 0.10),
                             control: CGPoint(x: rect.maxX - rect.width * 0.10, y: rect.minY))
            ctx.stroke(arc, with: .color(item.secondary),
                       style: StrokeStyle(lineWidth: 6, lineCap: .round))
            ctx.stroke(arc, with: .color(item.primary),
                       style: StrokeStyle(lineWidth: 4, lineCap: .round))
            var arcLight = Path()
            arcLight.move(to: CGPoint(x: rect.maxX - rect.width * 0.18, y: rect.maxY - 7.5))
            arcLight.addQuadCurve(to: CGPoint(x: rect.minX + rect.width * 0.24, y: rect.minY + rect.height * 0.10 - 1.5),
                                  control: CGPoint(x: rect.maxX - rect.width * 0.10, y: rect.minY - 1.5))
            ctx.stroke(arcLight, with: .color(Color.white.opacity(0.28)),
                       style: StrokeStyle(lineWidth: 1.2, lineCap: .round))
            let sx = rect.minX + rect.width * 0.24
            if lit {
                glow(&ctx, cx: sx, cy: rect.minY + rect.height * 0.30,
                     w: rect.width * 0.95, h: rect.height * 0.42,
                     colour: item.accent, strength: 0.40)
            }
            var shade = Path()
            shade.move(to: CGPoint(x: sx - rect.width * 0.24, y: rect.minY + rect.height * 0.24))
            shade.addArc(center: CGPoint(x: sx, y: rect.minY + rect.height * 0.24),
                         radius: rect.width * 0.24, startAngle: .degrees(180),
                         endAngle: .degrees(0), clockwise: false)
            shade.closeSubpath()
            let shadeBounds = CGRect(x: sx - rect.width * 0.24, y: rect.minY,
                                     width: rect.width * 0.48, height: rect.height * 0.24)
            vShade(&ctx, shade, in: shadeBounds,
                   top: item.primary.opacity(0.80), bottom: item.primary)
            ctx.fill(ellipse(cx: sx - rect.width * 0.08, cy: rect.minY + rect.height * 0.10,
                             w: rect.width * 0.16, h: rect.height * 0.07),
                     with: .color(Color.white.opacity(0.22)))
            if lit {
                // The bulb's own disc inside the dome, and the
                // pool it throws on the floor beneath.
                ctx.fill(ellipse(cx: sx, cy: rect.minY + rect.height * 0.245,
                                 w: rect.width * 0.36, h: 9),
                         with: .radialGradient(
                            Gradient(colors: [Color.white, item.accent]),
                            center: CGPoint(x: sx, y: rect.minY + rect.height * 0.245),
                            startRadius: 0, endRadius: rect.width * 0.18))
                ctx.fill(ellipse(cx: sx, cy: rect.maxY - 4,
                                 w: rect.width * 0.55, h: 10),
                         with: .color(item.accent.opacity(0.16)))
            }
        case "lantern":
            // A lantern on a wooden stand: the stand shaded, the
            // glass a warm gradient with a flame-heart when lit,
            // a glass highlight down one side either way.
            let post = CGRect(x: rect.midX - 3, y: rect.minY + rect.height * 0.30,
                              width: 6, height: rect.height * 0.68)
            ctx.fill(Path(post), with: .linearGradient(
                Gradient(colors: [item.secondary.opacity(0.80), item.secondary,
                                  item.secondary.opacity(0.88)]),
                startPoint: CGPoint(x: post.minX, y: post.midY),
                endPoint: CGPoint(x: post.maxX, y: post.midY)))
            let baseRect = CGRect(x: rect.midX - rect.width * 0.22, y: rect.maxY - 9,
                                  width: rect.width * 0.44, height: 9)
            vShade(&ctx, Path(ellipseIn: baseRect), in: baseRect,
                   top: item.secondary.opacity(0.85), bottom: item.secondary)
            let body = CGRect(x: rect.minX + rect.width * 0.20, y: rect.minY + rect.height * 0.06,
                              width: rect.width * 0.60, height: rect.height * 0.30)
            if lit {
                glow(&ctx, cx: body.midX, cy: body.midY, w: rect.width * 1.15,
                     h: rect.height * 0.55, colour: item.accent, strength: 0.45)
            }
            vShade(&ctx, Path(roundedRect: body, cornerRadius: 10), in: body,
                   top: lit ? item.accent : item.primary.opacity(0.55),
                   bottom: lit ? item.accent.opacity(0.72) : item.primary.opacity(0.85))
            if lit {
                // The flame's heart: a bright teardrop at the
                // lantern's centre.
                ctx.fill(ellipse(cx: body.midX, cy: body.midY + body.height * 0.08,
                                 w: body.width * 0.20, h: body.height * 0.42),
                         with: .radialGradient(
                            Gradient(colors: [Color.white, item.accent.opacity(0.4)]),
                            center: CGPoint(x: body.midX, y: body.midY + body.height * 0.08),
                            startRadius: 0, endRadius: body.width * 0.12))
            }
            // Glass: one bright streak down the left pane.
            ctx.fill(Path(roundedRect: CGRect(x: body.minX + body.width * 0.10, y: body.minY + 4,
                                              width: body.width * 0.10, height: body.height - 8),
                          cornerRadius: 3),
                     with: .color(Color.white.opacity(lit ? 0.30 : 0.38)))
            ctx.stroke(Path(roundedRect: body, cornerRadius: 10),
                       with: .color(item.secondary), lineWidth: 4)
            var ribs = Path()
            for t in [CGFloat(0.33), CGFloat(0.66)] {
                ribs.move(to: CGPoint(x: body.minX + body.width * t, y: body.minY))
                ribs.addLine(to: CGPoint(x: body.minX + body.width * t, y: body.maxY))
            }
            ctx.stroke(ribs, with: .color(item.secondary.opacity(0.7)), lineWidth: 2.5)
            let cap = CGRect(x: rect.midX - rect.width * 0.10, y: rect.minY,
                             width: rect.width * 0.20, height: 7)
            vShade(&ctx, Path(roundedRect: cap, cornerRadius: 3.5), in: cap,
                   top: item.secondary.opacity(0.85), bottom: item.secondary)
        case "mushroom":
            // A toadstool: a pale stem and a spotted cap, glowing
            // from underneath when the room is dark.
            if lit {
                ctx.fill(ellipse(cx: rect.midX, cy: rect.minY + rect.height * 0.42,
                                 w: rect.width * 1.5, h: rect.height * 0.5),
                         with: .radialGradient(
                            Gradient(colors: [item.accent.opacity(0.5), item.accent.opacity(0)]),
                            center: CGPoint(x: rect.midX, y: rect.minY + rect.height * 0.42),
                            startRadius: 0, endRadius: rect.width * 0.75))
            }
            var stem = Path()
            stem.move(to: CGPoint(x: rect.midX - rect.width * 0.10, y: rect.maxY - 4))
            stem.addQuadCurve(to: CGPoint(x: rect.midX - rect.width * 0.07, y: rect.minY + rect.height * 0.36),
                              control: CGPoint(x: rect.midX - rect.width * 0.13, y: rect.minY + rect.height * 0.6))
            stem.addLine(to: CGPoint(x: rect.midX + rect.width * 0.07, y: rect.minY + rect.height * 0.36))
            stem.addQuadCurve(to: CGPoint(x: rect.midX + rect.width * 0.10, y: rect.maxY - 4),
                              control: CGPoint(x: rect.midX + rect.width * 0.13, y: rect.minY + rect.height * 0.6))
            stem.closeSubpath()
            let stemBounds = CGRect(x: rect.midX - rect.width * 0.13, y: rect.minY + rect.height * 0.36,
                                    width: rect.width * 0.26, height: rect.height * 0.62)
            ctx.fill(stem, with: .linearGradient(
                Gradient(colors: [item.secondary.opacity(0.80), item.secondary,
                                  item.secondary.opacity(0.88)]),
                startPoint: CGPoint(x: stemBounds.minX, y: stemBounds.midY),
                endPoint: CGPoint(x: stemBounds.maxX, y: stemBounds.midY)))
            var cap = Path()
            cap.move(to: CGPoint(x: rect.minX + rect.width * 0.06, y: rect.minY + rect.height * 0.38))
            cap.addArc(center: CGPoint(x: rect.midX, y: rect.minY + rect.height * 0.38),
                       radius: rect.width * 0.44, startAngle: .degrees(180),
                       endAngle: .degrees(0), clockwise: false)
            cap.closeSubpath()
            // The cap is a dome: lit where the sky finds it,
            // deeper at its rim, spots sitting on its curve.
            ctx.fill(cap, with: .radialGradient(
                Gradient(colors: [item.primary.opacity(0.78), item.primary,
                                  item.primary.opacity(0.88)]),
                center: CGPoint(x: rect.midX - rect.width * 0.10,
                                y: rect.minY + rect.height * 0.16),
                startRadius: 0, endRadius: rect.width * 0.5))
            ctx.fill(Path(CGRect(x: rect.minX + rect.width * 0.06, y: rect.minY + rect.height * 0.36,
                                 width: rect.width * 0.88, height: rect.height * 0.05)),
                     with: .color(lit ? item.accent : item.primary.opacity(0.8)))
            for (fx, fy, s) in [(0.32, 0.16, 1.0), (0.55, 0.08, 0.7), (0.72, 0.20, 0.8)] as [(CGFloat, CGFloat, CGFloat)] {
                ctx.fill(ellipse(cx: rect.minX + rect.width * fx + 1, cy: rect.minY + rect.height * fy + 1.5,
                                 w: rect.width * 0.13 * s, h: rect.height * 0.09 * s),
                         with: .color(Color.black.opacity(0.08)))
                ctx.fill(ellipse(cx: rect.minX + rect.width * fx, cy: rect.minY + rect.height * fy,
                                 w: rect.width * 0.13 * s, h: rect.height * 0.09 * s),
                         with: .color(Color.white.opacity(0.85)))
            }
            if lit {
                // The glow pools on the floor at its foot.
                ctx.fill(ellipse(cx: rect.midX, cy: rect.maxY - 3,
                                 w: rect.width * 0.8, h: 12),
                         with: .color(item.accent.opacity(0.18)))
            }
        case "jar":
            // A firefly jar on a wooden stand: glass you can half
            // see through -- shaded, with a bright streak down one
            // side -- and the lights inside it, each with its own
            // small halo, brighter when the room is dark and they
            // are the point of it.
            let post = CGRect(x: rect.midX - 3, y: rect.minY + rect.height * 0.52,
                              width: 6, height: rect.height * 0.46)
            ctx.fill(Path(post), with: .linearGradient(
                Gradient(colors: [item.secondary.opacity(0.80), item.secondary,
                                  item.secondary.opacity(0.88)]),
                startPoint: CGPoint(x: post.minX, y: post.midY),
                endPoint: CGPoint(x: post.maxX, y: post.midY)))
            let baseRect = CGRect(x: rect.midX - rect.width * 0.22, y: rect.maxY - 9,
                                  width: rect.width * 0.44, height: 9)
            vShade(&ctx, Path(ellipseIn: baseRect), in: baseRect,
                   top: item.secondary.opacity(0.85), bottom: item.secondary)
            let jar = CGRect(x: rect.minX + rect.width * 0.16, y: rect.minY + rect.height * 0.08,
                             width: rect.width * 0.68, height: rect.height * 0.46)
            vShade(&ctx, Path(roundedRect: jar, cornerRadius: 12), in: jar,
                   top: item.primary.opacity(0.30), bottom: item.primary.opacity(0.55))
            for i in 0..<6 {
                let x = jar.minX + jar.width * CGFloat((i * 29 + 13) % 72 + 14) / 100
                let y = jar.minY + jar.height * CGFloat((i * 17 + 19) % 64 + 16) / 100
                if lit {
                    glow(&ctx, cx: x, cy: y, w: 20, h: 20, colour: item.accent, strength: 0.35)
                }
                ctx.fill(ellipse(cx: x, cy: y, w: lit ? 7 : 6, h: lit ? 7 : 6),
                         with: .color(item.accent.opacity(lit ? 0.95 : 0.55)))
                ctx.fill(ellipse(cx: x - 1, cy: y - 1, w: 2, h: 2),
                         with: .color(Color.white.opacity(lit ? 0.9 : 0.5)))
            }
            // The glass streak, over the fireflies, under the rim.
            ctx.fill(Path(roundedRect: CGRect(x: jar.minX + jar.width * 0.10, y: jar.minY + 5,
                                              width: jar.width * 0.09, height: jar.height - 10),
                          cornerRadius: 3),
                     with: .color(Color.white.opacity(0.30)))
            ctx.stroke(Path(roundedRect: jar, cornerRadius: 12),
                       with: .color(item.primary.opacity(0.9)), lineWidth: 2.5)
            let lid = CGRect(x: jar.minX + jar.width * 0.18, y: jar.minY - 7,
                             width: jar.width * 0.64, height: 9)
            vShade(&ctx, Path(roundedRect: lid, cornerRadius: 4), in: lid,
                   top: item.secondary.opacity(0.85), bottom: item.secondary)
        default: // paper moon
            // A paper globe on a stand: shaded paper, ribs that
            // darken towards the rim, and -- lit -- a halo and a
            // pool of its light on the floor.
            let post = CGRect(x: rect.midX - 2.5, y: rect.minY + rect.height * 0.34,
                              width: 5, height: rect.height * 0.64)
            ctx.fill(Path(post), with: .linearGradient(
                Gradient(colors: [item.secondary.opacity(0.80), item.secondary,
                                  item.secondary.opacity(0.88)]),
                startPoint: CGPoint(x: post.minX, y: post.midY),
                endPoint: CGPoint(x: post.maxX, y: post.midY)))
            let baseRect = CGRect(x: rect.midX - rect.width * 0.21, y: rect.maxY - 9,
                                  width: rect.width * 0.42, height: 9)
            vShade(&ctx, Path(ellipseIn: baseRect), in: baseRect,
                   top: item.secondary.opacity(0.85), bottom: item.secondary)
            let globe = CGRect(x: rect.minX + rect.width * 0.10, y: rect.minY,
                               width: rect.width * 0.80, height: rect.width * 0.80)
            if lit {
                glow(&ctx, cx: globe.midX, cy: globe.midY, w: globe.width * 1.7,
                     h: globe.height * 1.7, colour: item.accent, strength: 0.38)
                ctx.fill(ellipse(cx: rect.midX, cy: rect.maxY - 3,
                                 w: rect.width * 0.7, h: 11),
                         with: .color(item.accent.opacity(0.15)))
            }
            ctx.fill(Path(ellipseIn: globe),
                     with: .radialGradient(
                        Gradient(colors: [lit ? Color.white : item.primary,
                                          lit ? item.accent : item.primary.opacity(0.82),
                                          (lit ? item.accent : item.primary).opacity(0.72)]),
                        center: CGPoint(x: globe.midX - globe.width * 0.14,
                                        y: globe.midY - globe.height * 0.14),
                        startRadius: 0, endRadius: globe.width * 0.68))
            // Paper ribs, quiet at the crown, deeper at the rim.
            for t in [CGFloat(0.30), CGFloat(0.50), CGFloat(0.70)] {
                ctx.stroke(Path(ellipseIn: CGRect(x: globe.minX + globe.width * (0.5 - t / 2),
                                                  y: globe.minY,
                                                  width: globe.width * t, height: globe.height)),
                           with: .color(item.secondary.opacity(0.16 + Double(t) * 0.12)),
                           lineWidth: 1.4)
            }
            // The seam where the paper wraps the bottom.
            ctx.stroke(ellipse(cx: globe.midX, cy: globe.maxY - globe.height * 0.06,
                               w: globe.width * 0.5, h: globe.height * 0.10),
                       with: .color(item.secondary.opacity(0.20)), lineWidth: 1.2)
        }
    }

    static func corner(_ ctx: inout GraphicsContext, in rect: CGRect, item: MolibooRoomItem) {
        switch item.motif {
        case "vinyl":
            // Mid-century wood record console with turntable & stacked vinyl sleeves
            let body = CGRect(x: rect.minX + rect.width * 0.08, y: rect.minY + rect.height * 0.42,
                              width: rect.width * 0.84, height: rect.height * 0.42)
            vShade(&ctx, Path(roundedRect: body, cornerRadius: 5), in: body,
                   top: item.primary, bottom: item.primary.opacity(0.76))
            // Splayed legs
            for (x0, x1) in [(body.minX + 6, body.minX + 2), (body.maxX - 6, body.maxX - 2)] {
                var leg = Path()
                leg.move(to: CGPoint(x: x0, y: body.maxY))
                leg.addLine(to: CGPoint(x: x1, y: rect.maxY))
                ctx.stroke(leg, with: .color(item.primary.opacity(0.9)), lineWidth: 3.2)
            }
            // Turntable platter & vinyl disc on top
            let plinth = CGRect(x: body.minX + body.width * 0.10, y: body.minY - rect.height * 0.10,
                                width: body.width * 0.80, height: rect.height * 0.10)
            ctx.fill(Path(roundedRect: plinth, cornerRadius: 3), with: .color(item.secondary))
            ctx.fill(ellipse(cx: plinth.midX - 4, cy: plinth.minY, w: plinth.width * 0.54, h: 7),
                     with: .color(Color.black.opacity(0.88)))
            ctx.fill(ellipse(cx: plinth.midX - 4, cy: plinth.minY, w: plinth.width * 0.18, h: 3),
                     with: .color(item.accent))
            // Coloured vinyl record spines inside cubby
            let cubby = body.insetBy(dx: 7, dy: 8)
            ctx.fill(Path(roundedRect: cubby, cornerRadius: 3), with: .color(Color.black.opacity(0.28)))
            let spineColors = [item.accent, Color(red: 0.42, green: 0.64, blue: 0.76),
                               Color(red: 0.94, green: 0.78, blue: 0.42), Color(red: 0.54, green: 0.72, blue: 0.52),
                               Color(red: 0.82, green: 0.52, blue: 0.64)]
            for i in 0..<5 {
                let sx = cubby.minX + 3 + CGFloat(i) * (cubby.width * 0.14)
                ctx.fill(Path(CGRect(x: sx, y: cubby.minY + 3, width: cubby.width * 0.11, height: cubby.height - 5)),
                         with: .color(spineColors[i]))
            }
        case "hearth":
            // Cosy cast-iron mini stove with chimney pipe & warm ember window
            let pipe = CGRect(x: rect.midX - rect.width * 0.09, y: rect.minY,
                              width: rect.width * 0.18, height: rect.height * 0.44)
            vShade(&ctx, Path(pipe), in: pipe, top: item.primary, bottom: item.secondary)
            let stove = CGRect(x: rect.minX + rect.width * 0.12, y: rect.minY + rect.height * 0.40,
                               width: rect.width * 0.76, height: rect.height * 0.48)
            vShade(&ctx, Path(roundedRect: stove, cornerRadius: 10), in: stove,
                   top: item.primary, bottom: item.secondary)
            // Glowing ember firebox window
            let firebox = CGRect(x: stove.minX + stove.width * 0.18, y: stove.minY + stove.height * 0.22,
                                 width: stove.width * 0.64, height: stove.height * 0.44)
            ctx.fill(Path(roundedRect: firebox, cornerRadius: 6), with: .color(Color(red: 0.18, green: 0.08, blue: 0.06)))
            glow(&ctx, cx: firebox.midX, cy: firebox.midY + 2, w: firebox.width * 1.4, h: firebox.height * 1.4,
                 colour: item.accent, strength: 0.65)
            // Little flames
            var flame = Path()
            flame.move(to: CGPoint(x: firebox.minX + firebox.width * 0.22, y: firebox.maxY - 2))
            flame.addQuadCurve(to: CGPoint(x: firebox.midX, y: firebox.minY + firebox.height * 0.18),
                               control: CGPoint(x: firebox.minX + firebox.width * 0.30, y: firebox.midY))
            flame.addQuadCurve(to: CGPoint(x: firebox.maxX - firebox.width * 0.22, y: firebox.maxY - 2),
                               control: CGPoint(x: firebox.maxX - firebox.width * 0.30, y: firebox.midY))
            flame.closeSubpath()
            ctx.fill(flame, with: .color(Color(red: 1.0, green: 0.78, blue: 0.32)))
            // Stove legs
            for lx in [stove.minX + 6, stove.maxX - 11] {
                ctx.fill(Path(roundedRect: CGRect(x: lx, y: stove.maxY - 2, width: 5, height: rect.height * 0.14), cornerRadius: 2),
                         with: .color(item.secondary))
            }
        case "plants":
            let plants: [(CGFloat, CGFloat, CGFloat)] = [(0.22, 0.30, 1.0), (0.62, 0.48, 0.78), (0.42, 0.68, 0.6)]
            for (x, y, s) in plants {
                plant(&ctx, cx: rect.minX + rect.width * x,
                      base: rect.minY + rect.height * (y + 0.34 * s),
                      size: rect.width * 0.52 * s, leaf: item.primary, pot: item.secondary)
            }
        case "easel":
            let wood = item.primary
            for (top, bottom) in [(rect.midX, rect.minX + rect.width * 0.10),
                                  (rect.midX, rect.maxX - rect.width * 0.10),
                                  (rect.midX, rect.midX + rect.width * 0.06)] {
                var leg = Path()
                leg.move(to: CGPoint(x: top, y: rect.minY))
                leg.addLine(to: CGPoint(x: bottom, y: rect.maxY))
                ctx.stroke(leg, with: .color(wood.opacity(0.78)),
                           style: StrokeStyle(lineWidth: 6.5, lineCap: .round))
                ctx.stroke(leg, with: .color(wood),
                           style: StrokeStyle(lineWidth: 4.2, lineCap: .round))
            }
            let canvas = CGRect(x: rect.minX + rect.width * 0.08, y: rect.minY + rect.height * 0.10,
                                width: rect.width * 0.84, height: rect.height * 0.58)
            vShade(&ctx, Path(roundedRect: canvas, cornerRadius: 4), in: canvas,
                   top: item.secondary, bottom: item.secondary.opacity(0.78))
            ctx.drawLayer { layer in
                layer.clip(to: Path(roundedRect: canvas.insetBy(dx: 5, dy: 5), cornerRadius: 3))
                let inner = canvas.insetBy(dx: 5, dy: 5)
                layer.fill(Path(inner), with: .linearGradient(
                    Gradient(colors: [Color(red: 0.76, green: 0.84, blue: 0.92),
                                      Color(red: 0.90, green: 0.93, blue: 0.95)]),
                    startPoint: CGPoint(x: inner.midX, y: inner.minY),
                    endPoint: CGPoint(x: inner.midX, y: inner.maxY)))
                glow(&layer, cx: inner.minX + inner.width * 0.72, cy: inner.minY + inner.height * 0.24,
                     w: inner.width * 0.6, h: inner.width * 0.6,
                     colour: item.accent, strength: 0.45)
                layer.fill(ellipse(cx: inner.minX + inner.width * 0.72,
                                   cy: inner.minY + inner.height * 0.24,
                                   w: inner.width * 0.30, h: inner.width * 0.30),
                           with: .color(item.accent))
                var hill = Path()
                hill.move(to: CGPoint(x: inner.minX, y: inner.maxY))
                hill.addQuadCurve(to: CGPoint(x: inner.maxX, y: inner.maxY),
                                  control: CGPoint(x: inner.midX, y: inner.minY + inner.height * 0.36))
                hill.closeSubpath()
                layer.fill(hill, with: .linearGradient(
                    Gradient(colors: [Color(red: 0.54, green: 0.72, blue: 0.50),
                                      Color(red: 0.40, green: 0.60, blue: 0.40)]),
                    startPoint: CGPoint(x: inner.midX, y: inner.minY + inner.height * 0.5),
                    endPoint: CGPoint(x: inner.midX, y: inner.maxY)))
                // Unfinished on purpose: one bare corner, pencil lines.
                layer.fill(Path(CGRect(x: inner.maxX - inner.width * 0.30,
                                       y: inner.maxY - inner.height * 0.34,
                                       width: inner.width * 0.30, height: inner.height * 0.34)),
                           with: .color(item.secondary))
                var pencil = Path()
                for i in 0..<3 {
                    let py = inner.maxY - inner.height * (0.10 + CGFloat(i) * 0.08)
                    pencil.move(to: CGPoint(x: inner.maxX - inner.width * 0.26, y: py))
                    pencil.addLine(to: CGPoint(x: inner.maxX - inner.width * 0.05, y: py))
                }
                layer.stroke(pencil, with: .color(Color.black.opacity(0.25)), lineWidth: 1)
            }
            let tray = CGRect(x: rect.minX + rect.width * 0.04,
                              y: rect.minY + rect.height * 0.68,
                              width: rect.width * 0.92, height: 6)
            vShade(&ctx, Path(tray), in: tray, top: wood.opacity(0.9), bottom: wood.opacity(0.7))
        case "globe":
            // The whole world on a stand: a sea-blue sphere shaded
            // like a sphere -- land with coasts in shadow, a
            // meridian ring, and a wooden base heavy enough to
            // hold it.
            let wood = item.secondary
            let post = CGRect(x: rect.midX - 3, y: rect.minY + rect.height * 0.62,
                              width: 6, height: rect.height * 0.30)
            ctx.fill(Path(post), with: .linearGradient(
                Gradient(colors: [wood.opacity(0.78), wood, wood.opacity(0.86)]),
                startPoint: CGPoint(x: post.minX, y: post.midY),
                endPoint: CGPoint(x: post.maxX, y: post.midY)))
            let baseRect = CGRect(x: rect.minX + rect.width * 0.16,
                                  y: rect.maxY - rect.height * 0.09,
                                  width: rect.width * 0.68, height: rect.height * 0.09)
            vShade(&ctx, Path(roundedRect: baseRect, cornerRadius: 4), in: baseRect,
                   top: wood.opacity(0.88), bottom: wood.opacity(0.70))
            let globe = CGRect(x: rect.minX + rect.width * 0.10, y: rect.minY + rect.height * 0.04,
                               width: rect.width * 0.80, height: rect.width * 0.80)
            ctx.drawLayer { layer in
                layer.clip(to: Path(ellipseIn: globe))
                layer.fill(Path(globe), with: .radialGradient(
                    Gradient(colors: [item.primary.opacity(0.75), item.primary,
                                      item.primary.opacity(0.80)]),
                    center: CGPoint(x: globe.minX + globe.width * 0.34,
                                    y: globe.minY + globe.height * 0.30),
                    startRadius: 0, endRadius: globe.width * 0.72))
                for (fx, fy, fw, fh) in [(0.26, 0.28, 0.30, 0.22), (0.60, 0.20, 0.24, 0.18),
                                         (0.44, 0.55, 0.34, 0.26), (0.18, 0.62, 0.20, 0.16)] as [(CGFloat, CGFloat, CGFloat, CGFloat)] {
                    // Each landmass casts its coast into the sea
                    // before it is drawn itself.
                    layer.fill(ellipse(cx: globe.minX + globe.width * fx + 2,
                                       cy: globe.minY + globe.height * fy + 2.5,
                                       w: globe.width * fw, h: globe.height * fh),
                               with: .color(Color.black.opacity(0.13)))
                    layer.fill(ellipse(cx: globe.minX + globe.width * fx,
                                       cy: globe.minY + globe.height * fy,
                                       w: globe.width * fw, h: globe.height * fh),
                               with: .color(item.accent))
                    layer.fill(ellipse(cx: globe.minX + globe.width * (fx - fw * 0.14),
                                       cy: globe.minY + globe.height * (fy - fh * 0.16),
                                       w: globe.width * fw * 0.55, h: globe.height * fh * 0.5),
                               with: .color(Color.white.opacity(0.13)))
                }
                layer.fill(Path(globe), with: .linearGradient(
                    Gradient(colors: [Color.white.opacity(0.22), Color.white.opacity(0),
                                      Color.black.opacity(0.14)]),
                    startPoint: CGPoint(x: globe.minX, y: globe.minY),
                    endPoint: CGPoint(x: globe.maxX, y: globe.maxY)))
            }
            ctx.stroke(Path(ellipseIn: CGRect(x: globe.midX - globe.width * 0.20, y: globe.minY,
                                              width: globe.width * 0.40, height: globe.height)),
                       with: .color(wood.opacity(0.55)), lineWidth: 3.6)
            ctx.stroke(Path(ellipseIn: CGRect(x: globe.midX - globe.width * 0.20, y: globe.minY,
                                              width: globe.width * 0.40, height: globe.height)),
                       with: .color(wood.opacity(0.9)), lineWidth: 2.2)
        case "telescope":
            // A brass tube on a tripod, tipped up towards the
            // window: three shaded legs, a mount, and the tube
            // itself -- brass lit along its top, ringed with dark
            // bands, its wide end catching the light.
            let brass = item.primary
            let dark = item.secondary
            for baseX in [rect.minX + rect.width * 0.16, rect.midX, rect.maxX - rect.width * 0.16] {
                var leg = Path()
                leg.move(to: CGPoint(x: rect.midX, y: rect.minY + rect.height * 0.52))
                leg.addLine(to: CGPoint(x: baseX, y: rect.maxY - 2))
                ctx.stroke(leg, with: .color(dark.opacity(0.8)),
                           style: StrokeStyle(lineWidth: 5.6, lineCap: .round))
                ctx.stroke(leg, with: .color(dark),
                           style: StrokeStyle(lineWidth: 3.8, lineCap: .round))
            }
            var tube = Path()
            tube.move(to: CGPoint(x: rect.minX + rect.width * 0.14, y: rect.minY + rect.height * 0.52))
            tube.addLine(to: CGPoint(x: rect.minX + rect.width * 0.26, y: rect.minY + rect.height * 0.58))
            tube.addLine(to: CGPoint(x: rect.maxX - rect.width * 0.08, y: rect.minY + rect.height * 0.10))
            tube.addLine(to: CGPoint(x: rect.maxX - rect.width * 0.20, y: rect.minY + rect.height * 0.04))
            tube.closeSubpath()
            ctx.fill(tube, with: .color(brass))
            ctx.drawLayer { layer in
                layer.clip(to: tube)
                let tubeBounds = CGRect(x: rect.minX + rect.width * 0.14, y: rect.minY,
                                        width: rect.width * 0.78, height: rect.height * 0.58)
                // Cylindrical shading: bright along the top edge,
                // deep along the bottom.
                layer.fill(Path(tubeBounds), with: .linearGradient(
                    Gradient(colors: [Color.white.opacity(0.30), Color.white.opacity(0),
                                      Color.black.opacity(0.20)]),
                    startPoint: CGPoint(x: tubeBounds.minX, y: tubeBounds.minY),
                    endPoint: CGPoint(x: tubeBounds.maxX, y: tubeBounds.maxY)))
                // Two dark bands ring the tube.
                for t in [CGFloat(0.38), CGFloat(0.66)] {
                    let bx = tubeBounds.minX + tubeBounds.width * t
                    let by = tubeBounds.maxY - tubeBounds.height * t
                    var band = Path()
                    band.move(to: CGPoint(x: bx - rect.width * 0.045, y: by + rect.height * 0.055))
                    band.addLine(to: CGPoint(x: bx + rect.width * 0.045, y: by - rect.height * 0.055))
                    layer.stroke(band, with: .color(dark.opacity(0.65)), lineWidth: 4.5)
                }
            }
            // The objective glass at the wide end, lit.
            ctx.fill(ellipse(cx: rect.maxX - rect.width * 0.14, cy: rect.minY + rect.height * 0.07,
                             w: rect.width * 0.15, h: rect.height * 0.10),
                     with: .radialGradient(
                        Gradient(colors: [Color.white, item.accent]),
                        center: CGPoint(x: rect.maxX - rect.width * 0.155,
                                        y: rect.minY + rect.height * 0.055),
                        startRadius: 0, endRadius: rect.width * 0.08))
            ctx.fill(ellipse(cx: rect.midX, cy: rect.minY + rect.height * 0.52,
                             w: rect.width * 0.16, h: rect.width * 0.16),
                     with: .radialGradient(
                        Gradient(colors: [dark.opacity(0.80), dark]),
                        center: CGPoint(x: rect.midX - rect.width * 0.03,
                                        y: rect.minY + rect.height * 0.47),
                        startRadius: 0, endRadius: rect.width * 0.085))
            glow(&ctx, cx: rect.maxX - rect.width * 0.10, cy: rect.minY + rect.height * 0.30,
                 w: rect.width * 0.20, h: rect.height * 0.16,
                 colour: item.accent, strength: 0.30)
            ctx.fill(star(cx: rect.maxX - rect.width * 0.10, cy: rect.minY + rect.height * 0.30,
                          r: rect.width * 0.07),
                     with: .color(item.accent))
        default: // books and keepsakes share the shelf, not the things
            // A wooden bookcase: the frame shaded like timber, the
            // back panel deepening downwards, each shelf board lit
            // on its top edge and throwing a soft shade onto the
            // row beneath it.
            let frame = item.primary
            vShade(&ctx, Path(roundedRect: rect, cornerRadius: 6), in: rect,
                   top: frame.opacity(0.88), bottom: frame.opacity(0.74))
            let inner = rect.insetBy(dx: 6, dy: 6)
            ctx.fill(Path(inner), with: .linearGradient(
                Gradient(colors: [item.secondary.opacity(0.42), item.secondary.opacity(0.62)]),
                startPoint: CGPoint(x: inner.midX, y: inner.minY),
                endPoint: CGPoint(x: inner.midX, y: inner.maxY)))
            // Inner side shade, so the case has depth.
            ctx.fill(Path(CGRect(x: inner.minX, y: inner.minY, width: 5, height: inner.height)),
                     with: .linearGradient(
                        Gradient(colors: [Color.black.opacity(0.10), Color.black.opacity(0)]),
                        startPoint: CGPoint(x: inner.minX, y: inner.midY),
                        endPoint: CGPoint(x: inner.minX + 5, y: inner.midY)))
            ctx.fill(Path(CGRect(x: inner.maxX - 5, y: inner.minY, width: 5, height: inner.height)),
                     with: .linearGradient(
                        Gradient(colors: [Color.black.opacity(0), Color.black.opacity(0.10)]),
                        startPoint: CGPoint(x: inner.maxX - 5, y: inner.midY),
                        endPoint: CGPoint(x: inner.maxX, y: inner.midY)))
            let shelfH = inner.height / 3
            for row in 0..<3 {
                let base = inner.minY + shelfH * CGFloat(row + 1)
                if item.motif == "books" {
                    if row == 2 {
                        plant(&ctx, cx: inner.minX + inner.width * 0.24, base: base - 3,
                              size: inner.width * 0.36,
                              leaf: Color(red: 0.42, green: 0.64, blue: 0.44),
                              pot: Color(red: 0.78, green: 0.52, blue: 0.40))
                        books(&ctx, x: inner.minX + inner.width * 0.48, base: base - 3,
                              width: inner.width * 0.48, height: shelfH * 0.78, seed: row)
                    } else {
                        books(&ctx, x: inner.minX + 4, base: base - 3,
                              width: inner.width - 8, height: shelfH * 0.82, seed: row)
                    }
                } else {
                    keepsakes(&ctx, in: CGRect(x: inner.minX, y: base - shelfH,
                                               width: inner.width, height: shelfH),
                              item: item, row: row)
                }
                if row < 2 {
                    let board = CGRect(x: rect.minX + 3, y: base - 3,
                                       width: rect.width - 6, height: 6)
                    vShade(&ctx, Path(board), in: board,
                           top: frame.opacity(0.92), bottom: frame.opacity(0.72))
                    ctx.fill(Path(CGRect(x: board.minX, y: board.minY,
                                         width: board.width, height: 1.4)),
                             with: .color(Color.white.opacity(0.22)))
                    // The board's shade on the row below.
                    ctx.fill(Path(CGRect(x: inner.minX, y: base + 3,
                                         width: inner.width, height: 7)),
                             with: .linearGradient(
                                Gradient(colors: [Color.black.opacity(0.10), Color.black.opacity(0)]),
                                startPoint: CGPoint(x: inner.midX, y: base + 3),
                                endPoint: CGPoint(x: inner.midX, y: base + 10)))
                }
            }
        }
    }

    private static func books(_ ctx: inout GraphicsContext, x: CGFloat, base: CGFloat,
                              width: CGFloat, height: CGFloat, seed: Int) {
        let colours = [Color(red: 0.82, green: 0.50, blue: 0.40),
                       Color(red: 0.42, green: 0.62, blue: 0.74),
                       Color(red: 0.94, green: 0.76, blue: 0.44),
                       Color(red: 0.52, green: 0.70, blue: 0.54),
                       Color(red: 0.62, green: 0.54, blue: 0.80),
                       Color(red: 0.90, green: 0.84, blue: 0.72)]
        let count = 7
        let step = width / CGFloat(count)
        for i in 0..<count {
            let h = height * (0.78 + CGFloat((i * 17 + seed * 7) % 22) / 100)
            let book = CGRect(x: x + step * CGFloat(i) + 1.5, y: base - h,
                              width: step - 3, height: h)
            let spine = colours[(i + seed * 2) % colours.count]
            // A book, not a coloured brick: the spine shaded
            // round -- dark at its hinge edge, lit at its fore
            // edge -- with a title band, a gilt line, and the page
            // block showing pale at the top.
            ctx.fill(Path(roundedRect: book, cornerRadius: 2),
                     with: .linearGradient(
                        Gradient(colors: [spine.opacity(0.72), spine, spine.opacity(0.88)]),
                        startPoint: CGPoint(x: book.minX, y: book.midY),
                        endPoint: CGPoint(x: book.maxX, y: book.midY)))
            ctx.fill(Path(CGRect(x: book.minX + 2, y: book.minY + 1.5,
                                 width: book.width - 4, height: 3)),
                     with: .color(Color(red: 0.96, green: 0.93, blue: 0.85).opacity(0.9)))
            ctx.fill(Path(CGRect(x: book.minX + 2.5, y: book.minY + book.height * 0.22,
                                 width: book.width - 5, height: 2.2)),
                     with: .color(Color.white.opacity(0.55)))
            ctx.fill(Path(CGRect(x: book.minX + 2.5, y: book.maxY - book.height * 0.16,
                                 width: book.width - 5, height: 1.6)),
                     with: .color(Color(red: 0.92, green: 0.78, blue: 0.45).opacity(0.75)))
        }
    }

    private static func keepsakes(_ ctx: inout GraphicsContext, in rect: CGRect,
                                  item: MolibooRoomItem, row: Int) {
        let base = rect.maxY - 3
        switch row {
        case 0:
            // A jar and two shells: the jar glass shaded with a
            // bright streak, the shells ridged and lit.
            let jarRect = CGRect(x: rect.minX + rect.width * 0.10,
                                 y: base - rect.height * 0.66,
                                 width: rect.width * 0.30, height: rect.height * 0.66)
            vShade(&ctx, Path(roundedRect: jarRect, cornerRadius: 7), in: jarRect,
                   top: item.accent.opacity(0.55), bottom: item.accent.opacity(0.85))
            ctx.fill(Path(roundedRect: CGRect(x: jarRect.minX + jarRect.width * 0.14,
                                              y: jarRect.minY + 4,
                                              width: jarRect.width * 0.12, height: jarRect.height - 8),
                          cornerRadius: 3),
                     with: .color(Color.white.opacity(0.35)))
            ctx.fill(Path(CGRect(x: rect.minX + rect.width * 0.13, y: base - rect.height * 0.76,
                                 width: rect.width * 0.24, height: 6)),
                     with: .color(item.secondary))
            for t in [CGFloat(0.60), CGFloat(0.82)] {
                let shellRect = CGRect(x: rect.minX + rect.width * t - rect.width * 0.10,
                                       y: base - rect.height * 0.31,
                                       width: rect.width * 0.20, height: rect.height * 0.30)
                ctx.fill(Path(ellipseIn: shellRect),
                         with: .radialGradient(
                            Gradient(colors: [Color(red: 0.98, green: 0.92, blue: 0.84),
                                              Color(red: 0.90, green: 0.76, blue: 0.64)]),
                            center: CGPoint(x: shellRect.minX + shellRect.width * 0.35,
                                            y: shellRect.minY + shellRect.height * 0.30),
                            startRadius: 0, endRadius: shellRect.width * 0.6))
                for r in 1...2 {
                    var ridge = Path()
                    ridge.addArc(center: CGPoint(x: shellRect.midX, y: shellRect.maxY),
                                 radius: shellRect.width * 0.5 * (1 - CGFloat(r) * 0.28),
                                 startAngle: .degrees(200), endAngle: .degrees(340), clockwise: false)
                    ctx.stroke(ridge, with: .color(Color(red: 0.78, green: 0.60, blue: 0.48).opacity(0.5)),
                               lineWidth: 1)
                }
            }
        case 1:
            framedHill(&ctx, in: CGRect(x: rect.minX + rect.width * 0.08,
                                        y: base - rect.height * 0.80,
                                        width: rect.width * 0.44, height: rect.height * 0.80))
            plant(&ctx, cx: rect.minX + rect.width * 0.78, base: base,
                  size: rect.width * 0.34,
                  leaf: Color(red: 0.42, green: 0.64, blue: 0.44),
                  pot: Color(red: 0.78, green: 0.52, blue: 0.40))
        default:
            // Stacked stones and one star: each stone shaded like
            // a pebble and shadowing the one it rests on.
            for (t, w) in [(CGFloat(0.14), CGFloat(0.40)), (0.36, 0.32), (0.56, 0.24)] {
                let stoneRect = CGRect(x: rect.minX + rect.width * 0.30 - rect.width * w / 2,
                                       y: base - rect.height * t - rect.height * 0.12,
                                       width: rect.width * w, height: rect.height * 0.24)
                ctx.fill(Path(ellipseIn: stoneRect),
                         with: .radialGradient(
                            Gradient(colors: [Color(red: 0.80, green: 0.80, blue: 0.82),
                                              Color(red: 0.62, green: 0.62, blue: 0.65)]),
                            center: CGPoint(x: stoneRect.minX + stoneRect.width * 0.36,
                                            y: stoneRect.minY + stoneRect.height * 0.30),
                            startRadius: 0, endRadius: stoneRect.width * 0.55))
            }
            glow(&ctx, cx: rect.minX + rect.width * 0.76, cy: base - rect.height * 0.34,
                 w: rect.width * 0.34, h: rect.height * 0.6,
                 colour: Color(red: 0.98, green: 0.80, blue: 0.42), strength: 0.30)
            ctx.fill(star(cx: rect.minX + rect.width * 0.76, cy: base - rect.height * 0.34,
                          r: rect.width * 0.15),
                     with: .color(Color(red: 0.98, green: 0.80, blue: 0.42)))
        }
    }

    private static func plant(_ ctx: inout GraphicsContext, cx: CGFloat, base: CGFloat,
                              size: CGFloat, leaf: Color, pot: Color) {
        // A plant with real leaves: pointed leaf shapes along
        // curved stems, each leaf lit on one face with a vein down
        // its middle, in a shaded terracotta pot with soil.
        softShadow(&ctx, cx: cx, cy: base - 1, w: size * 0.62, h: size * 0.10, strength: 0.12)
        for i in 0..<7 {
            let angle = CGFloat(i) / 6 * .pi - .pi
            let x = cx + cos(angle) * size * 0.34
            let y = base - size * 0.72 + sin(angle) * size * 0.18 - size * 0.18
            var stem = Path()
            stem.move(to: CGPoint(x: cx, y: base - size * 0.30))
            stem.addQuadCurve(to: CGPoint(x: x, y: y),
                              control: CGPoint(x: cx + (x - cx) * 0.3, y: base - size * 0.62))
            ctx.stroke(stem, with: .color(leaf.opacity(0.8)), lineWidth: 2.2)
            // The leaf: base at the stem's heart, tip at (x, y).
            let heart = CGPoint(x: cx + (x - cx) * 0.35,
                                y: base - size * 0.52 + (y - (base - size * 0.52)) * 0.35)
            let leafShape = leafPath(cx: heart.x, cy: heart.y,
                                     length: size * 0.34, width: size * 0.085,
                                     dx: x - heart.x, dy: y - heart.y)
            ctx.fill(leafShape, with: .linearGradient(
                Gradient(colors: [leaf.opacity(i.isMultiple(of: 2) ? 1 : 0.85),
                                  leaf.opacity(0.78)]),
                startPoint: heart,
                endPoint: CGPoint(x: x, y: y)))
            var vein = Path()
            vein.move(to: heart)
            vein.addLine(to: CGPoint(x: x, y: y))
            ctx.stroke(vein, with: .color(Color.black.opacity(0.12)), lineWidth: 1)
        }
        var potPath = Path()
        potPath.move(to: CGPoint(x: cx - size * 0.26, y: base - size * 0.34))
        potPath.addLine(to: CGPoint(x: cx + size * 0.26, y: base - size * 0.34))
        potPath.addLine(to: CGPoint(x: cx + size * 0.19, y: base))
        potPath.addLine(to: CGPoint(x: cx - size * 0.19, y: base))
        potPath.closeSubpath()
        let potBounds = CGRect(x: cx - size * 0.26, y: base - size * 0.34,
                               width: size * 0.52, height: size * 0.34)
        vShade(&ctx, potPath, in: potBounds, top: pot, bottom: pot.opacity(0.74))
        // Soil at the pot's mouth, and the rim lit on top.
        ctx.fill(ellipse(cx: cx, cy: base - size * 0.345, w: size * 0.46, h: size * 0.07),
                 with: .color(Color(red: 0.30, green: 0.22, blue: 0.16)))
        let rim = CGRect(x: cx - size * 0.29, y: base - size * 0.40,
                         width: size * 0.58, height: size * 0.10)
        vShade(&ctx, Path(roundedRect: rim, cornerRadius: 3), in: rim,
               top: pot.opacity(0.92), bottom: pot.opacity(0.78))
    }

    // MARK: Plants, Wall Art & Foreground Decor

    static func roomPlant(_ ctx: inout GraphicsContext, in rect: CGRect, item: MolibooRoomItem) {
        switch item.motif {
        case "ivy":
            // Hanging woven basket with trailing green ivy vines
            let cx = rect.midX
            let basketY = rect.minY + rect.height * 0.30
            let basketW = rect.width * 0.56
            let basketH = rect.height * 0.20
            // Hanger cords
            for dx in [-basketW * 0.36, basketW * 0.36] {
                var cord = Path()
                cord.move(to: CGPoint(x: cx, y: rect.minY))
                cord.addLine(to: CGPoint(x: cx + dx, y: basketY))
                ctx.stroke(cord, with: .color(item.secondary.opacity(0.85)), lineWidth: 1.4)
            }
            let basket = CGRect(x: cx - basketW / 2, y: basketY, width: basketW, height: basketH)
            vShade(&ctx, Path(roundedRect: basket, cornerRadius: 8), in: basket,
                   top: item.secondary, bottom: item.secondary.opacity(0.75))
            // Trailing vines
            let vines: [(CGFloat, CGFloat)] = [(-0.28, 0.94), (-0.08, 0.86), (0.12, 0.98), (0.28, 0.82)]
            for (vx, vyEnd) in vines {
                let startX = cx + rect.width * vx
                var vine = Path()
                vine.move(to: CGPoint(x: startX, y: basket.minY + 3))
                vine.addQuadCurve(to: CGPoint(x: startX + rect.width * (vx * 0.3), y: rect.minY + rect.height * vyEnd),
                                  control: CGPoint(x: startX + rect.width * 0.08, y: rect.minY + rect.height * 0.65))
                ctx.stroke(vine, with: .color(item.primary), lineWidth: 1.6)
                for step in 0..<5 {
                    let t = 0.15 + CGFloat(step) * 0.18
                    let lx = startX + rect.width * (vx * 0.25 * t) + (step.isMultiple(of: 2) ? 4 : -4)
                    let ly = basket.minY + (rect.minY + rect.height * vyEnd - basket.minY) * t
                    ctx.fill(ellipse(cx: lx, cy: ly, w: 7, h: 5),
                             with: .color(step.isMultiple(of: 2) ? item.primary : item.accent))
                }
            }
        case "bonsai":
            // Sculpted mini pine bonsai in a glazed ceramic dish
            let dish = CGRect(x: rect.minX + rect.width * 0.14, y: rect.maxY - rect.height * 0.22,
                              width: rect.width * 0.72, height: rect.height * 0.18)
            vShade(&ctx, Path(roundedRect: dish, cornerRadius: 5), in: dish,
                   top: item.secondary, bottom: item.secondary.opacity(0.75))
            var trunk = Path()
            trunk.move(to: CGPoint(x: rect.midX - rect.width * 0.06, y: dish.minY + 2))
            trunk.addQuadCurve(to: CGPoint(x: rect.midX + rect.width * 0.08, y: rect.minY + rect.height * 0.34),
                               control: CGPoint(x: rect.midX - rect.width * 0.18, y: rect.midY))
            ctx.stroke(trunk, with: .color(item.accent), style: StrokeStyle(lineWidth: 5.5, lineCap: .round))
            let pads: [(CGFloat, CGFloat, CGFloat, CGFloat)] = [
                (0.32, 0.44, 0.38, 0.16),
                (0.60, 0.30, 0.44, 0.18),
                (0.46, 0.20, 0.36, 0.15),
            ]
            for (px, py, pw, ph) in pads {
                ctx.fill(ellipse(cx: rect.minX + rect.width * px, cy: rect.minY + rect.height * py,
                                 w: rect.width * pw, h: rect.height * ph),
                         with: .color(item.primary))
                ctx.fill(ellipse(cx: rect.minX + rect.width * px, cy: rect.minY + rect.height * (py - 0.02),
                                 w: rect.width * pw * 0.7, h: rect.height * ph * 0.55),
                         with: .color(item.primary.opacity(0.7)))
            }
        case "terrarium":
            // Glass dome terrarium on a wooden base with tiny moss hills & ferns
            let base = CGRect(x: rect.minX + rect.width * 0.16, y: rect.maxY - rect.height * 0.18,
                              width: rect.width * 0.68, height: rect.height * 0.14)
            vShade(&ctx, Path(roundedRect: base, cornerRadius: 5), in: base,
                   top: item.accent, bottom: item.accent.opacity(0.75))
            let domeRect = CGRect(x: rect.minX + rect.width * 0.18, y: rect.minY + rect.height * 0.16,
                                  width: rect.width * 0.64, height: rect.height * 0.68)
            var dome = Path()
            dome.move(to: CGPoint(x: domeRect.minX, y: domeRect.maxY))
            dome.addLine(to: CGPoint(x: domeRect.minX, y: domeRect.minY + domeRect.width * 0.5))
            dome.addArc(center: CGPoint(x: domeRect.midX, y: domeRect.minY + domeRect.width * 0.5),
                        radius: domeRect.width * 0.5, startAngle: .degrees(180), endAngle: .degrees(0), clockwise: false)
            dome.addLine(to: CGPoint(x: domeRect.maxX, y: domeRect.maxY))
            dome.closeSubpath()
            ctx.fill(dome, with: .color(item.secondary.opacity(0.38)))
            // Moss hill & tiny sprout inside
            ctx.fill(ellipse(cx: domeRect.midX, cy: domeRect.maxY - 6, w: domeRect.width * 0.80, h: domeRect.height * 0.24),
                     with: .color(item.primary))
            for dx in [-0.14, 0.0, 0.15] {
                ctx.fill(ellipse(cx: domeRect.midX + domeRect.width * dx, cy: domeRect.maxY - domeRect.height * 0.24,
                                 w: 8, h: 14), with: .color(item.primary.opacity(0.9)))
            }
            ctx.stroke(dome, with: .color(Color.white.opacity(0.65)), lineWidth: 1.6)
        default:
            // Broad-leaf Monstera in a warm terracotta pot
            let pot = CGRect(x: rect.minX + rect.width * 0.22, y: rect.maxY - rect.height * 0.34,
                             width: rect.width * 0.56, height: rect.height * 0.32)
            let potBody = polygon([
                CGPoint(x: pot.minX, y: pot.minY),
                CGPoint(x: pot.maxX, y: pot.minY),
                CGPoint(x: pot.maxX - pot.width * 0.14, y: pot.maxY),
                CGPoint(x: pot.minX + pot.width * 0.14, y: pot.maxY),
            ])
            vShade(&ctx, potBody, in: pot, top: item.secondary, bottom: item.secondary.opacity(0.75))
            let rim = CGRect(x: pot.minX - 3, y: pot.minY - 4, width: pot.width + 6, height: 7)
            vShade(&ctx, Path(roundedRect: rim, cornerRadius: 3), in: rim,
                   top: item.secondary.opacity(1.0), bottom: item.secondary.opacity(0.82))
            let leaves: [(CGFloat, CGFloat, CGFloat, CGFloat)] = [
                (0.28, 0.40, 0.36, 0.26),
                (0.72, 0.42, 0.36, 0.26),
                (0.50, 0.24, 0.40, 0.28),
                (0.36, 0.52, 0.28, 0.20),
                (0.64, 0.52, 0.28, 0.20),
            ]
            for (idx, (lx, ly, lw, lh)) in leaves.enumerated() {
                let cx = rect.minX + rect.width * lx
                let cy = rect.minY + rect.height * ly
                var stem = Path()
                stem.move(to: CGPoint(x: rect.midX, y: pot.minY))
                stem.addLine(to: CGPoint(x: cx, y: cy))
                ctx.stroke(stem, with: .color(item.primary.opacity(0.85)), lineWidth: 2)
                ctx.fill(ellipse(cx: cx, cy: cy, w: rect.width * lw, h: rect.height * lh),
                         with: .color(idx.isMultiple(of: 2) ? item.primary : item.accent))
            }
        }
    }

    static func wallArt(_ ctx: inout GraphicsContext, in rect: CGRect, item: MolibooRoomItem) {
        switch item.motif {
        case "triptych":
            // Three crisp botanical leaf prints in a neat row
            let gap = rect.width * 0.06
            let w3 = (rect.width - gap * 2) / 3
            for i in 0..<3 {
                let fr = CGRect(x: rect.minX + CGFloat(i) * (w3 + gap), y: rect.minY + rect.height * 0.08,
                                width: w3, height: rect.height * 0.84)
                softShadow(&ctx, cx: fr.midX, cy: fr.maxY + 1, w: fr.width * 0.9, h: 4, strength: 0.10)
                ctx.fill(Path(roundedRect: fr, cornerRadius: 3), with: .color(item.accent))
                let inner = fr.insetBy(dx: 2.5, dy: 2.5)
                ctx.fill(Path(roundedRect: inner, cornerRadius: 1.5), with: .color(item.secondary))
                ctx.fill(ellipse(cx: inner.midX, cy: inner.midY, w: inner.width * 0.45, h: inner.height * 0.56),
                         with: .color(item.primary.opacity(0.85)))
            }
        case "starmap":
            softShadow(&ctx, cx: rect.midX, cy: rect.maxY + 1.5, w: rect.width * 0.96, h: 5, strength: 0.12)
            vShade(&ctx, Path(roundedRect: rect, cornerRadius: 4), in: rect,
                   top: item.secondary, bottom: item.secondary.opacity(0.75))
            let inner = rect.insetBy(dx: 4, dy: 4)
            ctx.fill(Path(roundedRect: inner, cornerRadius: 2), with: .color(item.primary))
            let pts: [(CGFloat, CGFloat)] = [(0.24, 0.30), (0.48, 0.24), (0.68, 0.42), (0.56, 0.72), (0.30, 0.64)]
            var lines = Path()
            for (i, pt) in pts.enumerated() {
                let p = CGPoint(x: inner.minX + inner.width * pt.0, y: inner.minY + inner.height * pt.1)
                if i == 0 { lines.move(to: p) } else { lines.addLine(to: p) }
                ctx.fill(ellipse(cx: p.x, cy: p.y, w: 3, h: 3), with: .color(item.accent))
            }
            ctx.stroke(lines, with: .color(item.accent.opacity(0.55)), lineWidth: 0.8)
        case "sunset":
            softShadow(&ctx, cx: rect.midX, cy: rect.maxY + 1.5, w: rect.width * 0.96, h: 5, strength: 0.12)
            vShade(&ctx, Path(roundedRect: rect, cornerRadius: 4), in: rect,
                   top: item.secondary, bottom: item.secondary.opacity(0.75))
            let inner = rect.insetBy(dx: 4, dy: 4)
            ctx.drawLayer { layer in
                layer.clip(to: Path(roundedRect: inner, cornerRadius: 2))
                layer.fill(Path(inner), with: .linearGradient(
                    Gradient(colors: [item.primary, item.accent, Color(red: 0.32, green: 0.38, blue: 0.56)]),
                    startPoint: CGPoint(x: inner.midX, y: inner.minY),
                    endPoint: CGPoint(x: inner.midX, y: inner.maxY)))
                layer.fill(ellipse(cx: inner.midX, cy: inner.minY + inner.height * 0.56,
                                   w: inner.width * 0.34, h: inner.width * 0.34),
                           with: .color(Color(red: 1.0, green: 0.92, blue: 0.72)))
            }
        case "garland":
            var twine = Path()
            twine.move(to: CGPoint(x: rect.minX, y: rect.minY + rect.height * 0.20))
            twine.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY + rect.height * 0.20),
                               control: CGPoint(x: rect.midX, y: rect.minY + rect.height * 0.55))
            ctx.stroke(twine, with: .color(item.secondary), lineWidth: 1.4)
            let tints = [item.accent, Color(red: 0.48, green: 0.68, blue: 0.76), Color(red: 0.54, green: 0.72, blue: 0.52)]
            for i in 0..<3 {
                let px = rect.minX + rect.width * (0.12 + CGFloat(i) * 0.28)
                let py = rect.minY + rect.height * (i == 1 ? 0.34 : 0.26)
                let card = CGRect(x: px, y: py, width: rect.width * 0.24, height: rect.height * 0.46)
                ctx.fill(Path(roundedRect: card, cornerRadius: 2), with: .color(item.primary))
                let photo = CGRect(x: card.minX + 2, y: card.minY + 2, width: card.width - 4, height: card.height * 0.66)
                ctx.fill(Path(photo), with: .color(tints[i]))
            }
        default:
            framedHill(&ctx, in: rect)
        }
    }

    static func roomDecor(_ ctx: inout GraphicsContext, in rect: CGRect,
                          item: MolibooRoomItem, period: MolibooTimeOfDay) {
        switch item.motif {
        case "cushions":
            // Stacked embroidered floor cushions
            let bot = CGRect(x: rect.minX + rect.width * 0.08, y: rect.maxY - rect.height * 0.38,
                             width: rect.width * 0.84, height: rect.height * 0.34)
            vShade(&ctx, Path(roundedRect: bot, cornerRadius: 10), in: bot,
                   top: item.secondary, bottom: item.secondary.opacity(0.76))
            let top = CGRect(x: rect.minX + rect.width * 0.16, y: bot.minY - rect.height * 0.28,
                             width: rect.width * 0.68, height: rect.height * 0.30)
            vShade(&ctx, Path(roundedRect: top, cornerRadius: 10), in: top,
                   top: item.primary, bottom: item.primary.opacity(0.78))
            ctx.stroke(Path(roundedRect: top.insetBy(dx: 4, dy: 4), cornerRadius: 6),
                       with: .color(item.accent.opacity(0.85)), lineWidth: 1.4)
        case "plush":
            // Cute stitched plush bear sitting on the rug
            let cx = rect.midX
            let body = CGRect(x: cx - rect.width * 0.24, y: rect.midY,
                              width: rect.width * 0.48, height: rect.height * 0.42)
            vShade(&ctx, Path(ellipseIn: body), in: body, top: item.primary, bottom: item.primary.opacity(0.78))
            ctx.fill(ellipse(cx: cx, cy: body.midY + 2, w: body.width * 0.56, h: body.height * 0.56),
                     with: .color(item.secondary))
            let headR = rect.width * 0.38
            let headY = rect.minY + rect.height * 0.38
            for dx in [-headR * 0.38, headR * 0.38] {
                ctx.fill(ellipse(cx: cx + dx, cy: headY - headR * 0.38, w: headR * 0.36, h: headR * 0.36),
                         with: .color(item.primary))
            }
            ctx.fill(ellipse(cx: cx, cy: headY, w: headR, h: headR * 0.92), with: .color(item.primary))
            ctx.fill(ellipse(cx: cx, cy: headY + 3, w: headR * 0.44, h: headR * 0.34), with: .color(item.secondary))
            for dx in [-headR * 0.16, headR * 0.16] {
                ctx.fill(ellipse(cx: cx + dx, cy: headY - 2, w: 3, h: 3), with: .color(Color.black.opacity(0.85)))
            }
            // Little bow tie
            ctx.fill(ellipse(cx: cx, cy: body.minY + 3, w: 10, h: 5), with: .color(item.accent))
        case "candles":
            // Three warm beeswax pillar candles on a tray
            let tray = CGRect(x: rect.minX + rect.width * 0.12, y: rect.maxY - rect.height * 0.16,
                              width: rect.width * 0.76, height: rect.height * 0.12)
            ctx.fill(Path(ellipseIn: tray), with: .color(item.secondary))
            let pillars: [(CGFloat, CGFloat, CGFloat)] = [(0.30, 0.44, 0.16), (0.50, 0.62, 0.18), (0.70, 0.38, 0.16)]
            for (px, ph, pw) in pillars {
                let cx = rect.minX + rect.width * px
                let cw = rect.width * pw
                let ch = rect.height * ph
                let cr = CGRect(x: cx - cw / 2, y: tray.minY - ch + 3, width: cw, height: ch)
                vShade(&ctx, Path(roundedRect: cr, cornerRadius: 3), in: cr,
                       top: item.primary, bottom: item.primary.opacity(0.82))
                if period.isDark {
                    glow(&ctx, cx: cx, cy: cr.minY - 4, w: 28, h: 28, colour: item.accent, strength: 0.60)
                }
                ctx.fill(ellipse(cx: cx, cy: cr.minY - 4, w: 4.5, h: 7), with: .color(item.accent))
            }
        default:
            // Low wooden tea table with a ceramic cup & little saucer
            let top = CGRect(x: rect.minX + rect.width * 0.08, y: rect.minY + rect.height * 0.56,
                             width: rect.width * 0.84, height: rect.height * 0.16)
            for lx in [top.minX + 6, top.maxX - 11] {
                ctx.fill(Path(roundedRect: CGRect(x: lx, y: top.maxY - 2, width: 5, height: rect.height * 0.28), cornerRadius: 2),
                         with: .color(item.primary.opacity(0.85)))
            }
            vShade(&ctx, Path(roundedRect: top, cornerRadius: 5), in: top,
                   top: item.primary, bottom: item.primary.opacity(0.76))
            // Teacup & teapot
            let pot = CGRect(x: top.minX + top.width * 0.18, y: top.minY - rect.height * 0.22,
                             width: top.width * 0.30, height: rect.height * 0.24)
            vShade(&ctx, Path(ellipseIn: pot), in: pot, top: item.accent, bottom: item.accent.opacity(0.78))
            let cup = CGRect(x: top.minX + top.width * 0.60, y: top.minY - rect.height * 0.14,
                             width: top.width * 0.20, height: rect.height * 0.16)
            vShade(&ctx, Path(roundedRect: cup, cornerRadius: 4), in: cup,
                   top: item.secondary, bottom: item.secondary.opacity(0.82))
        }
    }
}
