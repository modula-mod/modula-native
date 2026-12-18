import SwiftUI

// The room itself, painted (2026-12-17; drawn richer 2026-12-18 --
// gradient walls, the window's light pooled on the floor, a far hill
// range behind the near one, and the second set of pieces). One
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
    static let designAspect: CGFloat = 1.95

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
        room(&ctx, in: frame, selection: selection, period: period, now: now)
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
        ctx.fill(Path(rect), with: .linearGradient(
            Gradient(colors: [item.primary, item.secondary.opacity(0.72)]),
            startPoint: CGPoint(x: rect.midX, y: rect.minY),
            endPoint: CGPoint(x: rect.midX, y: rect.maxY)))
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
                     period: MolibooTimeOfDay, now: Date) {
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
        let leftWall = polygon([p(0, 0), p(0.14, 0.05), p(0.14, 0.60), p(0, 1)])
        let rightWall = polygon([p(1, 0), p(0.86, 0.05), p(0.86, 0.60), p(1, 1)])
        ctx.fill(leftWall, with: .linearGradient(
            Gradient(colors: [wall.secondary.opacity(0.62), wall.secondary.opacity(0.88)]),
            startPoint: p(0, 0.3), endPoint: p(0.14, 0.3)))
        ctx.fill(rightWall, with: .linearGradient(
            Gradient(colors: [wall.secondary.opacity(0.86), wall.secondary.opacity(0.58)]),
            startPoint: p(0.86, 0.3), endPoint: p(1, 0.3)))
        ctx.fill(polygon([p(0, 0), p(1, 0), p(0.86, 0.05), p(0.14, 0.05)]),
                 with: .linearGradient(
                    Gradient(colors: [Color.white, wall.primary.opacity(0.55)]),
                    startPoint: p(0.5, 0), endPoint: p(0.5, 0.05)))

        let back = CGRect(x: w * 0.14, y: h * 0.05, width: w * 0.72, height: h * 0.55)
        wallSurface(&ctx, in: Path(back), bounds: back, item: wall)
        // Skirting where wall meets floor, and the soft shadow the
        // wall throws onto the floor just beneath it.
        ctx.fill(Path(CGRect(x: back.minX, y: back.maxY - h * 0.018,
                             width: back.width, height: h * 0.018)),
                 with: .color(Color.white.opacity(0.85)))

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
        clock(&ctx, centre: p(0.695, 0.165), radius: w * 0.042, now: now)
        // One small framed hill beside the clock, the room's own art.
        framedHill(&ctx, in: CGRect(x: w * 0.755, y: h * 0.115, width: w * 0.075, height: h * 0.10))

        // A soft shadow where the corner piece meets the floor, so
        // it stands in the room rather than floating on it.
        shadow(&ctx, cx: w * 0.24, cy: h * 0.615, w: w * 0.17, h: h * 0.035)
        corner(&ctx, in: CGRect(x: w * 0.165, y: h * 0.24, width: w * 0.15, height: h * 0.37),
               item: selection.item(.corner))

        let rugItem = selection.item(.rug)
        if rugItem.motif != "none" {
            ctx.fill(ellipse(cx: w * 0.50, cy: h * 0.865, w: w * 0.50, h: h * 0.21),
                     with: .color(Color.black.opacity(0.10)))
            rug(&ctx, in: CGRect(x: w * 0.26, y: h * 0.76, width: w * 0.48, height: h * 0.20),
                item: rugItem)
        }

        let lampItem = selection.item(.lamp)
        let lit = MolibooRoomLight.lampLit(period: period, lamp: lampItem)
        if lampItem.motif != "none" {
            lamp(&ctx, in: CGRect(x: w * 0.755, y: h * 0.30, width: w * 0.13, height: h * 0.42),
                 item: lampItem, lit: lit)
        }

        bed(&ctx, in: CGRect(x: w * 0.025, y: h * 0.64, width: w * 0.345, height: h * 0.26),
            item: selection.item(.bed))
        seat(&ctx, in: CGRect(x: w * 0.65, y: h * 0.645, width: w * 0.325, height: h * 0.255),
             item: selection.item(.seat))

        // The hour, over everything: evening and night dim the room
        // the way the window already says they should, and a lit lamp
        // answers with its own warm pool. Day adds nothing.
        if period.isDark {
            ctx.fill(Path(CGRect(origin: .zero, size: size)),
                     with: .color(nightDim(period)))
            if lit {
                let centre = p(0.82, 0.38)
                ctx.fill(ellipse(cx: centre.x, cy: centre.y, w: w * 0.62, h: h * 0.62),
                         with: .radialGradient(
                            Gradient(colors: [Color(red: 1, green: 0.82, blue: 0.48).opacity(0.42),
                                              Color(red: 1, green: 0.82, blue: 0.48).opacity(0)]),
                            center: centre, startRadius: 0, endRadius: w * 0.31))
            }
        }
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
                }
            case "dots":
                let stepX = bounds.width / 9
                let stepY = bounds.height / 6
                for row in 0..<6 {
                    for col in 0..<9 {
                        let x = bounds.minX + stepX * (CGFloat(col) + (row.isMultiple(of: 2) ? 0.5 : 0.95))
                        let y = bounds.minY + stepY * (CGFloat(row) + 0.5)
                        layer.fill(ellipse(cx: x, cy: y, w: 5, h: 5),
                                   with: .color(Color.white.opacity(0.5)))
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
            if item.motif == "herringbone" {
                // Short planks laid point to point: alternating
                // diagonal strokes, row by row, so the zigzag reads
                // flat in a thumbnail and in perspective in the room.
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
                        layer.stroke(plank,
                                     with: .color((row + col) % 3 == 0
                                                  ? item.accent.opacity(0.65)
                                                  : item.secondary.opacity(0.75)),
                                     style: StrokeStyle(lineWidth: cellH * 0.62, lineCap: .square))
                    }
                }
            } else if item.motif == "stones" {
                // River stones: rounded ellipses in a loose grid,
                // each one a slightly different grey, grout lines in
                // the accent between them.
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
                        layer.fill(ellipse(cx: cx, cy: cy,
                                           w: cellW * 0.86, h: cellH * 0.80),
                                   with: .color(tone == 0 ? item.secondary
                                                : tone == 1 ? item.primary
                                                : item.accent.opacity(0.55)))
                    }
                }
            } else if item.motif == "tiles" {
                let rows = 5
                let cols = 8
                for row in 0...rows {
                    let t = CGFloat(row) / CGFloat(rows)
                    let y = bounds.minY + bounds.height * (perspective ? t * t * 0.6 + t * 0.4 : t)
                    var p = Path()
                    p.move(to: CGPoint(x: bounds.minX, y: y))
                    p.addLine(to: CGPoint(x: bounds.maxX, y: y))
                    layer.stroke(p, with: .color(line), lineWidth: 2)
                }
                for col in 0...cols {
                    let t = CGFloat(col) / CGFloat(cols)
                    let topX = perspective
                        ? bounds.minX + bounds.width * (0.14 + t * 0.72)
                        : bounds.minX + bounds.width * t
                    var p = Path()
                    p.move(to: CGPoint(x: topX, y: bounds.minY))
                    p.addLine(to: CGPoint(x: bounds.minX + bounds.width * t, y: bounds.maxY))
                    layer.stroke(p, with: .color(line), lineWidth: 2)
                }
            } else {
                // Boards running away from the viewer, with the odd
                // join, so the floor has a direction and a scale.
                let cols = 9
                for col in 0...cols {
                    let t = CGFloat(col) / CGFloat(cols)
                    let topX = perspective
                        ? bounds.minX + bounds.width * (0.14 + t * 0.72)
                        : bounds.minX + bounds.width * t
                    var p = Path()
                    p.move(to: CGPoint(x: topX, y: bounds.minY))
                    p.addLine(to: CGPoint(x: bounds.minX + bounds.width * t, y: bounds.maxY))
                    layer.stroke(p, with: .color(line), lineWidth: 1.6)
                    if col < cols {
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
        }
    }

    // MARK: Window, clock, picture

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
        ctx.fill(arch(rect.insetBy(dx: -5, dy: -5)), with: .color(frame))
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
                layer.fill(ellipse(cx: mx, cy: my, w: rect.width * 0.30, h: rect.width * 0.30),
                           with: .color(Color(red: 0.97, green: 0.94, blue: 0.82)))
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
                // Two quiet clouds.
                for (cx, cy, s) in [(0.30, 0.22, 1.0), (0.74, 0.36, 0.7)] as [(CGFloat, CGFloat, CGFloat)] {
                    let x = rect.minX + rect.width * cx
                    let y = rect.minY + rect.height * cy
                    let cloud = Color.white.opacity(period == .evening ? 0.55 : 0.9)
                    layer.fill(ellipse(cx: x, cy: y, w: rect.width * 0.42 * s, h: rect.height * 0.09 * s),
                               with: .color(cloud))
                    layer.fill(ellipse(cx: x - rect.width * 0.08 * s, cy: y - rect.height * 0.03 * s,
                                       w: rect.width * 0.24 * s, h: rect.height * 0.09 * s),
                               with: .color(cloud))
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
            layer.fill(farHills, with: .color(period.ground.opacity(0.45)))
            // Hills and one tree, in the period's own ground tone.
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
            layer.fill(hills, with: .color(period.ground))
            let tx = rect.minX + rect.width * 0.18
            layer.fill(Path(CGRect(x: tx - 1.6, y: rect.minY + rect.height * 0.72,
                                   width: 3.2, height: rect.height * 0.16)),
                       with: .color(Color(red: 0.36, green: 0.26, blue: 0.18)))
            layer.fill(ellipse(cx: tx, cy: rect.minY + rect.height * 0.66,
                               w: rect.width * 0.24, h: rect.height * 0.20),
                       with: .color(period.ground.opacity(0.82)))
            // Glass sheen: one quiet diagonal of reflected light,
            // dimmer after dark so the night stays outside.
            layer.fill(polygon([CGPoint(x: rect.minX + rect.width * 0.08, y: rect.maxY),
                                CGPoint(x: rect.minX + rect.width * 0.42, y: rect.minY),
                                CGPoint(x: rect.minX + rect.width * 0.62, y: rect.minY),
                                CGPoint(x: rect.minX + rect.width * 0.28, y: rect.maxY)]),
                       with: .color(Color.white.opacity(period.isDark ? 0.05 : 0.13)))
        }
        // Panes and sill.
        var panes = Path()
        panes.move(to: CGPoint(x: rect.midX, y: rect.minY))
        panes.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        panes.move(to: CGPoint(x: rect.minX, y: rect.minY + rect.height * 0.52))
        panes.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + rect.height * 0.52))
        ctx.stroke(panes, with: .color(frame), lineWidth: 4)
        ctx.fill(Path(roundedRect: CGRect(x: rect.minX - 8, y: rect.maxY + 2,
                                          width: rect.width + 16, height: 7),
                      cornerRadius: 3.5),
                 with: .color(frame))
        // Curtains in the wall's accent, tied back.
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
        }
    }

    private static func clock(_ ctx: inout GraphicsContext, centre: CGPoint,
                              radius: CGFloat, now: Date) {
        ctx.fill(ellipse(cx: centre.x, cy: centre.y + radius * 0.16,
                         w: radius * 2.2, h: radius * 2.2),
                 with: .color(Color.black.opacity(0.10)))
        ctx.fill(ellipse(cx: centre.x, cy: centre.y, w: radius * 2.2, h: radius * 2.2),
                 with: .color(Color(red: 0.50, green: 0.38, blue: 0.28)))
        ctx.fill(ellipse(cx: centre.x, cy: centre.y, w: radius * 2, h: radius * 2),
                 with: .color(Color(red: 0.98, green: 0.96, blue: 0.90)))
        for i in 0..<12 {
            let angle = CGFloat(i) * .pi / 6
            let x = centre.x + sin(angle) * radius * 0.82
            let y = centre.y - cos(angle) * radius * 0.82
            ctx.fill(ellipse(cx: x, cy: y, w: 2.4, h: 2.4),
                       with: .color(Color.black.opacity(0.55)))
        }
        let parts = Calendar.current.dateComponents([.hour, .minute], from: now)
        let minute = CGFloat(parts.minute ?? 0)
        let hour = CGFloat((parts.hour ?? 0) % 12) + minute / 60
        func hand(_ turns: CGFloat, _ length: CGFloat, _ width: CGFloat) {
            var path = Path()
            path.move(to: centre)
            path.addLine(to: CGPoint(x: centre.x + sin(turns * 2 * .pi) * length,
                                     y: centre.y - cos(turns * 2 * .pi) * length))
            ctx.stroke(path, with: .color(Color.black.opacity(0.78)),
                       style: StrokeStyle(lineWidth: width, lineCap: .round))
        }
        hand(hour / 12, radius * 0.52, 3)
        hand(minute / 60, radius * 0.76, 2.2)
        ctx.fill(ellipse(cx: centre.x, cy: centre.y, w: 4.5, h: 4.5),
                 with: .color(Color(red: 0.82, green: 0.48, blue: 0.34)))
    }

    private static func framedHill(_ ctx: inout GraphicsContext, in rect: CGRect) {
        ctx.fill(Path(roundedRect: rect, cornerRadius: 4),
                 with: .color(Color(red: 0.50, green: 0.38, blue: 0.28)))
        let inner = rect.insetBy(dx: 4, dy: 4)
        ctx.drawLayer { layer in
            layer.clip(to: Path(roundedRect: inner, cornerRadius: 2))
            layer.fill(Path(inner), with: .color(Color(red: 0.80, green: 0.88, blue: 0.94)))
            layer.fill(ellipse(cx: inner.minX + inner.width * 0.74,
                               cy: inner.minY + inner.height * 0.26,
                               w: inner.width * 0.30, h: inner.width * 0.30),
                       with: .color(Color(red: 0.98, green: 0.80, blue: 0.42)))
            var hill = Path()
            hill.move(to: CGPoint(x: inner.minX, y: inner.maxY))
            hill.addQuadCurve(to: CGPoint(x: inner.maxX, y: inner.maxY),
                              control: CGPoint(x: inner.midX, y: inner.minY + inner.height * 0.30))
            hill.closeSubpath()
            layer.fill(hill, with: .color(Color(red: 0.48, green: 0.68, blue: 0.46)))
        }
    }

    // MARK: Furniture

    static func rug(_ ctx: inout GraphicsContext, in rect: CGRect, item: MolibooRoomItem) {
        ctx.drawLayer { layer in
            let oval = Path(ellipseIn: rect)
            layer.clip(to: oval)
            layer.fill(Path(rect), with: .color(item.primary))
            switch item.motif {
            case "rings":
                for i in 1...4 {
                    let t = CGFloat(i) / 5
                    layer.stroke(Path(ellipseIn: rect.insetBy(dx: rect.width * 0.5 * t * 0.9,
                                                              dy: rect.height * 0.5 * t * 0.9)),
                                 with: .color(i.isMultiple(of: 2) ? item.accent.opacity(0.8)
                                                : item.secondary),
                                 lineWidth: 5)
                }
            case "stripes":
                let colours = [item.primary, item.secondary, item.accent, item.secondary]
                let step = rect.width / 9
                for i in 0..<9 {
                    layer.fill(Path(CGRect(x: rect.minX + step * CGFloat(i), y: rect.minY,
                                           width: step, height: rect.height)),
                               with: .color(colours[i % colours.count]))
                }
            case "meadow":
                for i in 0..<26 {
                    let x = rect.minX + rect.width * CGFloat((i * 31 + 9) % 88 + 6) / 100
                    let y = rect.minY + rect.height * CGFloat((i * 19 + 13) % 76 + 12) / 100
                    if i % 4 == 0 {
                        layer.fill(ellipse(cx: x, cy: y, w: 6, h: 6),
                                   with: .color(item.accent))
                    } else {
                        var blade = Path()
                        blade.move(to: CGPoint(x: x, y: y + 5))
                        blade.addQuadCurve(to: CGPoint(x: x + 3, y: y - 6),
                                           control: CGPoint(x: x, y: y - 2))
                        layer.stroke(blade, with: .color(item.secondary), lineWidth: 1.8)
                    }
                }
            case "clouds":
                // Puffs on a sky: overlapping soft ellipses, the
                // palest at the top where the light catches them.
                for (fx, fy, s) in [(0.28, 0.38, 1.0), (0.55, 0.30, 0.8), (0.74, 0.42, 0.9),
                                    (0.42, 0.58, 0.9), (0.66, 0.64, 0.75)] as [(CGFloat, CGFloat, CGFloat)] {
                    let x = rect.minX + rect.width * fx
                    let y = rect.minY + rect.height * fy
                    layer.fill(ellipse(cx: x, cy: y, w: rect.width * 0.34 * s, h: rect.height * 0.42 * s),
                               with: .color(item.secondary.opacity(0.95)))
                    layer.fill(ellipse(cx: x - rect.width * 0.07 * s, cy: y - rect.height * 0.08 * s,
                                       w: rect.width * 0.18 * s, h: rect.height * 0.26 * s),
                               with: .color(item.secondary))
                }
            case "checks":
                // Woven checks: stripes both ways in the secondary,
                // so the crossings darken into squares by themselves.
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
            default: // bloom
                for i in 0..<8 {
                    let angle = CGFloat(i) * .pi / 4
                    let x = rect.midX + cos(angle) * rect.width * 0.17
                    let y = rect.midY + sin(angle) * rect.height * 0.24
                    layer.fill(ellipse(cx: x, cy: y, w: rect.width * 0.20, h: rect.height * 0.34),
                               with: .color(item.secondary.opacity(0.85)))
                }
                layer.fill(ellipse(cx: rect.midX, cy: rect.midY,
                                   w: rect.width * 0.16, h: rect.height * 0.30),
                           with: .color(item.accent))
            }
        }
        ctx.stroke(Path(ellipseIn: rect), with: .color(item.secondary.opacity(0.8)), lineWidth: 3)
    }

    static func bed(_ ctx: inout GraphicsContext, in rect: CGRect, item: MolibooRoomItem) {
        shadow(&ctx, cx: rect.midX, cy: rect.maxY - rect.height * 0.04,
               w: rect.width * 1.02, h: rect.height * 0.16)
        switch item.motif {
        case "nest":
            ctx.fill(ellipse(cx: rect.midX, cy: rect.minY + rect.height * 0.66,
                             w: rect.width, h: rect.height * 0.68),
                     with: .color(item.secondary))
            ctx.fill(ellipse(cx: rect.midX, cy: rect.minY + rect.height * 0.60,
                             w: rect.width * 0.84, h: rect.height * 0.56),
                     with: .color(item.primary))
            ctx.fill(ellipse(cx: rect.midX, cy: rect.minY + rect.height * 0.62,
                             w: rect.width * 0.58, h: rect.height * 0.36),
                     with: .color(Color.white.opacity(0.92)))
            // One small star cushion, tucked in.
            ctx.fill(star(cx: rect.minX + rect.width * 0.74,
                          cy: rect.minY + rect.height * 0.52, r: rect.width * 0.11),
                     with: .color(item.accent))
        case "canopy":
            // Posts, leaf curtain, then the bed under it.
            for x in [rect.minX + rect.width * 0.05, rect.maxX - rect.width * 0.05] {
                ctx.fill(Path(roundedRect: CGRect(x: x - 3, y: rect.minY,
                                                  width: 6, height: rect.height * 0.94),
                              cornerRadius: 3),
                         with: .color(Color(red: 0.50, green: 0.38, blue: 0.28)))
            }
            for i in 0..<16 {
                let x = rect.minX + rect.width * CGFloat(i) / 15
                let y = rect.minY + rect.height * (0.05 + CGFloat((i * 13) % 10) / 90)
                ctx.fill(ellipse(cx: x, cy: y, w: rect.width * 0.15, h: rect.height * 0.20),
                         with: .color(item.primary.opacity(i.isMultiple(of: 2) ? 0.95 : 0.78)))
            }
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
            var sling = Path()
            sling.move(to: CGPoint(x: rect.minX + rect.width * 0.24, y: rect.minY + rect.height * 0.40))
            sling.addQuadCurve(to: CGPoint(x: rect.maxX - rect.width * 0.24, y: rect.minY + rect.height * 0.40),
                               control: CGPoint(x: rect.midX, y: rect.minY + rect.height * 0.78))
            sling.addQuadCurve(to: CGPoint(x: rect.minX + rect.width * 0.24, y: rect.minY + rect.height * 0.40),
                               control: CGPoint(x: rect.midX, y: rect.minY + rect.height * 0.52))
            sling.closeSubpath()
            ctx.fill(sling, with: .color(item.secondary))
            ctx.fill(Path(roundedRect: CGRect(x: rect.minX + rect.width * 0.16,
                                              y: rect.minY + rect.height * 0.34,
                                              width: rect.width * 0.22, height: rect.height * 0.22),
                          cornerRadius: 9),
                     with: .color(Color.white.opacity(0.95)))
            ctx.fill(star(cx: rect.maxX - rect.width * 0.30, cy: rect.minY + rect.height * 0.50,
                          r: rect.width * 0.07),
                     with: .color(item.accent))
        case "loft":
            // Posts, a ladder, the bed up top and a cushion corner
            // underneath, because the space under a loft is a den.
            let wood = item.primary
            for x in [rect.minX + rect.width * 0.05, rect.maxX - rect.width * 0.05] {
                ctx.fill(Path(roundedRect: CGRect(x: x - 3.5, y: rect.minY + rect.height * 0.04,
                                                  width: 7, height: rect.height * 0.92),
                              cornerRadius: 3.5),
                         with: .color(wood))
            }
            mattress(&ctx, in: CGRect(x: rect.minX + rect.width * 0.03,
                                      y: rect.minY,
                                      width: rect.width * 0.94, height: rect.height * 0.42),
                     quilt: item.secondary, trim: item.accent)
            for i in 0..<3 {
                let y = rect.minY + rect.height * (0.52 + CGFloat(i) * 0.15)
                ctx.fill(Path(CGRect(x: rect.maxX - rect.width * 0.24, y: y,
                                     width: rect.width * 0.16, height: 5)),
                         with: .color(wood))
            }
            ctx.fill(Path(roundedRect: CGRect(x: rect.minX + rect.width * 0.10,
                                              y: rect.minY + rect.height * 0.72,
                                              width: rect.width * 0.52, height: rect.height * 0.22),
                          cornerRadius: 10),
                     with: .color(item.accent.opacity(0.85)))
            ctx.fill(Path(roundedRect: CGRect(x: rect.minX + rect.width * 0.14,
                                              y: rect.minY + rect.height * 0.66,
                                              width: rect.width * 0.20, height: rect.height * 0.14),
                          cornerRadius: 7),
                     with: .color(Color.white.opacity(0.95)))
        default: // daybed
            headboard(&ctx, in: rect, colour: item.primary)
            mattress(&ctx, in: CGRect(x: rect.minX + rect.width * 0.06,
                                      y: rect.minY + rect.height * 0.44,
                                      width: rect.width * 0.94, height: rect.height * 0.52),
                     quilt: item.secondary, trim: item.accent)
            // Patchwork squares on the quilt's front.
            let front = CGRect(x: rect.minX + rect.width * 0.30,
                               y: rect.minY + rect.height * 0.66,
                               width: rect.width * 0.66, height: rect.height * 0.24)
            let colours = [item.accent, Color(red: 0.88, green: 0.62, blue: 0.58),
                           Color(red: 0.94, green: 0.88, blue: 0.74), item.secondary]
            for i in 0..<6 {
                ctx.fill(Path(CGRect(x: front.minX + front.width * CGFloat(i) / 6,
                                     y: front.minY, width: front.width / 6 - 2,
                                     height: front.height)),
                         with: .color(colours[i % colours.count].opacity(0.9)))
            }
        }
    }

    private static func headboard(_ ctx: inout GraphicsContext, in rect: CGRect, colour: Color) {
        ctx.fill(Path(roundedRect: CGRect(x: rect.minX, y: rect.minY + rect.height * 0.10,
                                          width: rect.width * 0.13, height: rect.height * 0.80),
                      cornerRadius: rect.width * 0.06),
                 with: .color(colour))
        ctx.fill(ellipse(cx: rect.minX + rect.width * 0.065, cy: rect.minY + rect.height * 0.08,
                         w: rect.width * 0.10, h: rect.width * 0.10),
                 with: .color(colour))
    }

    private static func mattress(_ ctx: inout GraphicsContext, in rect: CGRect,
                                 quilt: Color, trim: Color) {
        // Legs, base, mattress, quilt folded back, one pillow.
        for x in [rect.minX + rect.width * 0.05, rect.maxX - rect.width * 0.05] {
            ctx.fill(Path(CGRect(x: x - 3, y: rect.maxY - rect.height * 0.14,
                                 width: 6, height: rect.height * 0.16)),
                     with: .color(Color(red: 0.44, green: 0.32, blue: 0.22)))
        }
        ctx.fill(Path(roundedRect: CGRect(x: rect.minX, y: rect.minY + rect.height * 0.30,
                                          width: rect.width, height: rect.height * 0.62),
                      cornerRadius: 12),
                 with: .color(quilt))
        ctx.fill(Path(roundedRect: CGRect(x: rect.minX, y: rect.minY + rect.height * 0.12,
                                          width: rect.width, height: rect.height * 0.30),
                      cornerRadius: 12),
                 with: .color(Color.white.opacity(0.95)))
        ctx.fill(Path(roundedRect: CGRect(x: rect.minX + rect.width * 0.26,
                                          y: rect.minY + rect.height * 0.16,
                                          width: rect.width * 0.74, height: rect.height * 0.30),
                      cornerRadius: 12),
                 with: .color(quilt))
        ctx.fill(Path(CGRect(x: rect.minX + rect.width * 0.26,
                             y: rect.minY + rect.height * 0.16,
                             width: 5, height: rect.height * 0.30)),
                 with: .color(trim))
        ctx.fill(Path(roundedRect: CGRect(x: rect.minX + rect.width * 0.03,
                                          y: rect.minY,
                                          width: rect.width * 0.24, height: rect.height * 0.30),
                      cornerRadius: 10),
                 with: .color(Color.white))
    }

    static func seat(_ ctx: inout GraphicsContext, in rect: CGRect, item: MolibooRoomItem) {
        shadow(&ctx, cx: rect.midX, cy: rect.maxY - rect.height * 0.04,
               w: rect.width * 1.02, h: rect.height * 0.16)
        switch item.motif {
        case "cushions":
            let cushions: [(CGFloat, CGFloat, CGFloat, Color)] = [
                (0.06, 0.62, 0.52, item.primary), (0.46, 0.66, 0.50, item.secondary),
                (0.24, 0.40, 0.50, item.accent), (0.36, 0.16, 0.38, item.primary),
            ]
            for (x, y, w, colour) in cushions {
                ctx.fill(Path(roundedRect: CGRect(x: rect.minX + rect.width * x,
                                                  y: rect.minY + rect.height * y,
                                                  width: rect.width * w,
                                                  height: rect.height * 0.30),
                              cornerRadius: rect.height * 0.15),
                         with: .color(colour))
                ctx.fill(ellipse(cx: rect.minX + rect.width * (x + w / 2),
                                 cy: rect.minY + rect.height * (y + 0.15), w: 6, h: 6),
                         with: .color(Color.black.opacity(0.16)))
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
            }
        case "bench":
            // A low, long bench: cushion top in the secondary, one
            // accent cushion to lean on, short legs, a shelf below.
            for x in [rect.minX + rect.width * 0.08, rect.maxX - rect.width * 0.08] {
                ctx.fill(Path(CGRect(x: x - 3, y: rect.maxY - rect.height * 0.16,
                                     width: 6, height: rect.height * 0.16)),
                         with: .color(Color(red: 0.44, green: 0.32, blue: 0.22)))
            }
            ctx.fill(Path(roundedRect: CGRect(x: rect.minX + rect.width * 0.03,
                                              y: rect.minY + rect.height * 0.58,
                                              width: rect.width * 0.94, height: rect.height * 0.16),
                          cornerRadius: 7),
                     with: .color(item.primary))
            ctx.fill(Path(roundedRect: CGRect(x: rect.minX, y: rect.minY + rect.height * 0.30,
                                              width: rect.width, height: rect.height * 0.32),
                          cornerRadius: 13),
                     with: .color(item.secondary))
            ctx.fill(Path(roundedRect: CGRect(x: rect.minX + rect.width * 0.06,
                                              y: rect.minY + rect.height * 0.08,
                                              width: rect.width * 0.40, height: rect.height * 0.30),
                          cornerRadius: 11),
                     with: .color(item.secondary.opacity(0.85)))
            ctx.fill(Path(roundedRect: CGRect(x: rect.minX + rect.width * 0.58,
                                              y: rect.minY + rect.height * 0.14,
                                              width: rect.width * 0.30, height: rect.height * 0.26),
                          cornerRadius: 10),
                     with: .color(item.accent))
        default: // pebble chair
            sofaBody(&ctx, in: CGRect(x: rect.minX + rect.width * 0.14,
                                      y: rect.minY + rect.height * 0.14,
                                      width: rect.width * 0.72, height: rect.height * 0.86),
                     item: item, seats: 1, backHeight: 0.52)
        }
    }

    private static func sofaBody(_ ctx: inout GraphicsContext, in rect: CGRect,
                                 item: MolibooRoomItem, seats: Int, backHeight: CGFloat) {
        for x in [rect.minX + rect.width * 0.08, rect.maxX - rect.width * 0.08] {
            ctx.fill(Path(CGRect(x: x - 3, y: rect.maxY - rect.height * 0.10,
                                 width: 6, height: rect.height * 0.12)),
                     with: .color(Color(red: 0.44, green: 0.32, blue: 0.22)))
        }
        ctx.fill(Path(roundedRect: CGRect(x: rect.minX + rect.width * 0.06, y: rect.minY,
                                          width: rect.width * 0.88,
                                          height: rect.height * (backHeight + 0.24)),
                      cornerRadius: rect.width * 0.16),
                 with: .color(item.secondary))
        // Back cushions.
        let cushionW = rect.width * 0.80 / CGFloat(seats)
        for i in 0..<seats {
            ctx.fill(Path(roundedRect: CGRect(
                        x: rect.minX + rect.width * 0.10 + cushionW * CGFloat(i) + 3,
                        y: rect.minY + rect.height * 0.07,
                        width: cushionW - 6, height: rect.height * backHeight),
                          cornerRadius: 14),
                     with: .color(item.primary))
        }
        // Arms and the seat itself.
        for x in [rect.minX, rect.maxX - rect.width * 0.17] {
            ctx.fill(Path(roundedRect: CGRect(x: x, y: rect.minY + rect.height * 0.38,
                                              width: rect.width * 0.17,
                                              height: rect.height * 0.54),
                          cornerRadius: rect.width * 0.085),
                     with: .color(item.secondary))
        }
        ctx.fill(Path(roundedRect: CGRect(x: rect.minX + rect.width * 0.10,
                                          y: rect.minY + rect.height * 0.60,
                                          width: rect.width * 0.80, height: rect.height * 0.24),
                      cornerRadius: 12),
                 with: .color(item.primary))
        ctx.fill(Path(roundedRect: CGRect(x: rect.minX + rect.width * 0.06,
                                          y: rect.minY + rect.height * 0.80,
                                          width: rect.width * 0.88, height: rect.height * 0.14),
                      cornerRadius: 8),
                 with: .color(item.secondary))
        // One cushion in the accent, leaning where a being would.
        ctx.fill(Path(roundedRect: CGRect(x: rect.minX + rect.width * 0.16,
                                          y: rect.minY + rect.height * 0.44,
                                          width: rect.width * 0.24, height: rect.height * 0.26),
                      cornerRadius: 9),
                 with: .color(item.accent))
    }

    static func lamp(_ ctx: inout GraphicsContext, in rect: CGRect,
                     item: MolibooRoomItem, lit: Bool) {
        shadow(&ctx, cx: rect.midX, cy: rect.maxY - 3, w: rect.width * 0.6, h: 8)
        switch item.motif {
        case "arc":
            ctx.fill(ellipse(cx: rect.maxX - rect.width * 0.18, cy: rect.maxY - 4,
                             w: rect.width * 0.36, h: 9),
                     with: .color(item.secondary))
            var arc = Path()
            arc.move(to: CGPoint(x: rect.maxX - rect.width * 0.18, y: rect.maxY - 6))
            arc.addQuadCurve(to: CGPoint(x: rect.minX + rect.width * 0.24, y: rect.minY + rect.height * 0.10),
                             control: CGPoint(x: rect.maxX - rect.width * 0.10, y: rect.minY))
            ctx.stroke(arc, with: .color(item.primary),
                       style: StrokeStyle(lineWidth: 4.5, lineCap: .round))
            var shade = Path()
            let sx = rect.minX + rect.width * 0.24
            shade.move(to: CGPoint(x: sx - rect.width * 0.24, y: rect.minY + rect.height * 0.24))
            shade.addArc(center: CGPoint(x: sx, y: rect.minY + rect.height * 0.24),
                         radius: rect.width * 0.24, startAngle: .degrees(180),
                         endAngle: .degrees(0), clockwise: false)
            shade.closeSubpath()
            ctx.fill(shade, with: .color(item.primary))
            if lit {
                ctx.fill(ellipse(cx: sx, cy: rect.minY + rect.height * 0.26,
                                 w: rect.width * 0.34, h: 10),
                         with: .color(item.accent))
            }
        case "lantern":
            ctx.fill(Path(CGRect(x: rect.midX - 3, y: rect.minY + rect.height * 0.30,
                                 width: 6, height: rect.height * 0.68)),
                     with: .color(item.secondary))
            ctx.fill(ellipse(cx: rect.midX, cy: rect.maxY - 4, w: rect.width * 0.44, h: 9),
                     with: .color(item.secondary))
            let body = CGRect(x: rect.minX + rect.width * 0.20, y: rect.minY + rect.height * 0.06,
                              width: rect.width * 0.60, height: rect.height * 0.30)
            ctx.fill(Path(roundedRect: body, cornerRadius: 10),
                     with: .color(lit ? item.accent : item.primary.opacity(0.75)))
            ctx.stroke(Path(roundedRect: body, cornerRadius: 10),
                       with: .color(item.secondary), lineWidth: 4)
            var ribs = Path()
            for t in [CGFloat(0.33), CGFloat(0.66)] {
                ribs.move(to: CGPoint(x: body.minX + body.width * t, y: body.minY))
                ribs.addLine(to: CGPoint(x: body.minX + body.width * t, y: body.maxY))
            }
            ctx.stroke(ribs, with: .color(item.secondary.opacity(0.7)), lineWidth: 2.5)
            ctx.fill(Path(roundedRect: CGRect(x: rect.midX - rect.width * 0.10, y: rect.minY,
                                              width: rect.width * 0.20, height: 7),
                          cornerRadius: 3.5),
                     with: .color(item.secondary))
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
            ctx.fill(stem, with: .color(item.secondary))
            var cap = Path()
            cap.move(to: CGPoint(x: rect.minX + rect.width * 0.06, y: rect.minY + rect.height * 0.38))
            cap.addArc(center: CGPoint(x: rect.midX, y: rect.minY + rect.height * 0.38),
                       radius: rect.width * 0.44, startAngle: .degrees(180),
                       endAngle: .degrees(0), clockwise: false)
            cap.closeSubpath()
            ctx.fill(cap, with: .color(item.primary))
            ctx.fill(Path(CGRect(x: rect.minX + rect.width * 0.06, y: rect.minY + rect.height * 0.36,
                                 width: rect.width * 0.88, height: rect.height * 0.05)),
                     with: .color(lit ? item.accent : item.primary.opacity(0.8)))
            for (fx, fy, s) in [(0.32, 0.16, 1.0), (0.55, 0.08, 0.7), (0.72, 0.20, 0.8)] as [(CGFloat, CGFloat, CGFloat)] {
                ctx.fill(ellipse(cx: rect.minX + rect.width * fx, cy: rect.minY + rect.height * fy,
                                 w: rect.width * 0.13 * s, h: rect.height * 0.09 * s),
                         with: .color(Color.white.opacity(0.85)))
            }
        case "jar":
            // A firefly jar on a wooden stand: glass you can half
            // see through, and the lights inside it, brighter when
            // the room is dark and they are the point of it.
            ctx.fill(Path(CGRect(x: rect.midX - 3, y: rect.minY + rect.height * 0.52,
                                 width: 6, height: rect.height * 0.46)),
                     with: .color(item.secondary))
            ctx.fill(ellipse(cx: rect.midX, cy: rect.maxY - 4, w: rect.width * 0.44, h: 9),
                     with: .color(item.secondary))
            let jar = CGRect(x: rect.minX + rect.width * 0.16, y: rect.minY + rect.height * 0.08,
                             width: rect.width * 0.68, height: rect.height * 0.46)
            ctx.fill(Path(roundedRect: jar, cornerRadius: 12),
                     with: .color(item.primary.opacity(0.45)))
            ctx.stroke(Path(roundedRect: jar, cornerRadius: 12),
                       with: .color(item.primary.opacity(0.9)), lineWidth: 2.5)
            ctx.fill(Path(roundedRect: CGRect(x: jar.minX + jar.width * 0.18, y: jar.minY - 7,
                                              width: jar.width * 0.64, height: 9),
                          cornerRadius: 4),
                     with: .color(item.secondary))
            for i in 0..<6 {
                let x = jar.minX + jar.width * CGFloat((i * 29 + 13) % 72 + 14) / 100
                let y = jar.minY + jar.height * CGFloat((i * 17 + 19) % 64 + 16) / 100
                ctx.fill(ellipse(cx: x, cy: y, w: lit ? 9 : 7, h: lit ? 9 : 7),
                         with: .color(item.accent.opacity(lit ? 0.95 : 0.55)))
            }
        default: // paper moon
            ctx.fill(Path(CGRect(x: rect.midX - 2.5, y: rect.minY + rect.height * 0.34,
                                 width: 5, height: rect.height * 0.64)),
                     with: .color(item.secondary))
            ctx.fill(ellipse(cx: rect.midX, cy: rect.maxY - 4, w: rect.width * 0.42, h: 9),
                     with: .color(item.secondary))
            let globe = CGRect(x: rect.minX + rect.width * 0.10, y: rect.minY,
                               width: rect.width * 0.80, height: rect.width * 0.80)
            ctx.fill(Path(ellipseIn: globe),
                     with: .radialGradient(
                        Gradient(colors: [lit ? Color.white : item.primary,
                                          lit ? item.accent : item.primary.opacity(0.82)]),
                        center: CGPoint(x: globe.midX - globe.width * 0.14,
                                        y: globe.midY - globe.height * 0.14),
                        startRadius: 0, endRadius: globe.width * 0.62))
            // Paper ribs, quiet.
            for t in [CGFloat(0.30), CGFloat(0.50), CGFloat(0.70)] {
                ctx.stroke(Path(ellipseIn: CGRect(x: globe.minX + globe.width * (0.5 - t / 2),
                                                  y: globe.minY,
                                                  width: globe.width * t, height: globe.height)),
                           with: .color(item.secondary.opacity(0.16)), lineWidth: 1.4)
            }
        }
    }

    static func corner(_ ctx: inout GraphicsContext, in rect: CGRect, item: MolibooRoomItem) {
        switch item.motif {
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
                ctx.stroke(leg, with: .color(wood),
                           style: StrokeStyle(lineWidth: 5, lineCap: .round))
            }
            let canvas = CGRect(x: rect.minX + rect.width * 0.08, y: rect.minY + rect.height * 0.10,
                                width: rect.width * 0.84, height: rect.height * 0.58)
            ctx.fill(Path(roundedRect: canvas, cornerRadius: 4), with: .color(item.secondary))
            ctx.drawLayer { layer in
                layer.clip(to: Path(roundedRect: canvas.insetBy(dx: 5, dy: 5), cornerRadius: 3))
                let inner = canvas.insetBy(dx: 5, dy: 5)
                layer.fill(Path(inner), with: .color(Color(red: 0.82, green: 0.88, blue: 0.94)))
                layer.fill(ellipse(cx: inner.minX + inner.width * 0.72,
                                   cy: inner.minY + inner.height * 0.24,
                                   w: inner.width * 0.34, h: inner.width * 0.34),
                           with: .color(item.accent))
                var hill = Path()
                hill.move(to: CGPoint(x: inner.minX, y: inner.maxY))
                hill.addQuadCurve(to: CGPoint(x: inner.maxX, y: inner.maxY),
                                  control: CGPoint(x: inner.midX, y: inner.minY + inner.height * 0.36))
                hill.closeSubpath()
                layer.fill(hill, with: .color(Color(red: 0.50, green: 0.70, blue: 0.48)))
                // Unfinished on purpose: one bare corner, pencil lines.
                layer.fill(Path(CGRect(x: inner.maxX - inner.width * 0.30,
                                       y: inner.maxY - inner.height * 0.34,
                                       width: inner.width * 0.30, height: inner.height * 0.34)),
                           with: .color(item.secondary))
            }
            ctx.fill(Path(CGRect(x: rect.minX + rect.width * 0.04,
                                 y: rect.minY + rect.height * 0.68,
                                 width: rect.width * 0.92, height: 6)),
                     with: .color(wood))
        case "globe":
            // The whole world on a stand: a sea-blue sphere with the
            // land drawn as soft blobs, a meridian ring, and a
            // wooden base heavy enough to hold it.
            let wood = item.secondary
            ctx.fill(Path(CGRect(x: rect.midX - 3, y: rect.minY + rect.height * 0.62,
                                 width: 6, height: rect.height * 0.30)),
                     with: .color(wood))
            ctx.fill(Path(roundedRect: CGRect(x: rect.minX + rect.width * 0.16,
                                              y: rect.maxY - rect.height * 0.09,
                                              width: rect.width * 0.68, height: rect.height * 0.09),
                          cornerRadius: 4),
                     with: .color(wood))
            let globe = CGRect(x: rect.minX + rect.width * 0.10, y: rect.minY + rect.height * 0.04,
                               width: rect.width * 0.80, height: rect.width * 0.80)
            ctx.drawLayer { layer in
                layer.clip(to: Path(ellipseIn: globe))
                layer.fill(Path(globe), with: .color(item.primary))
                for (fx, fy, fw, fh) in [(0.26, 0.28, 0.30, 0.22), (0.60, 0.20, 0.24, 0.18),
                                         (0.44, 0.55, 0.34, 0.26), (0.18, 0.62, 0.20, 0.16)] as [(CGFloat, CGFloat, CGFloat, CGFloat)] {
                    layer.fill(ellipse(cx: globe.minX + globe.width * fx,
                                       cy: globe.minY + globe.height * fy,
                                       w: globe.width * fw, h: globe.height * fh),
                               with: .color(item.accent))
                }
                layer.fill(Path(globe), with: .linearGradient(
                    Gradient(colors: [Color.white.opacity(0.22), Color.white.opacity(0),
                                      Color.black.opacity(0.10)]),
                    startPoint: CGPoint(x: globe.minX, y: globe.minY),
                    endPoint: CGPoint(x: globe.maxX, y: globe.maxY)))
            }
            ctx.stroke(Path(ellipseIn: CGRect(x: globe.midX - globe.width * 0.20, y: globe.minY,
                                              width: globe.width * 0.40, height: globe.height)),
                       with: .color(wood.opacity(0.8)), lineWidth: 2.4)
        case "telescope":
            // A brass tube on a tripod, tipped up towards the
            // window: three legs, a mount, and the tube itself with
            // its wide end catching the light.
            let brass = item.primary
            let dark = item.secondary
            for baseX in [rect.minX + rect.width * 0.16, rect.midX, rect.maxX - rect.width * 0.16] {
                var leg = Path()
                leg.move(to: CGPoint(x: rect.midX, y: rect.minY + rect.height * 0.52))
                leg.addLine(to: CGPoint(x: baseX, y: rect.maxY - 2))
                ctx.stroke(leg, with: .color(dark),
                           style: StrokeStyle(lineWidth: 4.5, lineCap: .round))
            }
            var tube = Path()
            tube.move(to: CGPoint(x: rect.minX + rect.width * 0.14, y: rect.minY + rect.height * 0.52))
            tube.addLine(to: CGPoint(x: rect.minX + rect.width * 0.26, y: rect.minY + rect.height * 0.58))
            tube.addLine(to: CGPoint(x: rect.maxX - rect.width * 0.08, y: rect.minY + rect.height * 0.10))
            tube.addLine(to: CGPoint(x: rect.maxX - rect.width * 0.20, y: rect.minY + rect.height * 0.04))
            tube.closeSubpath()
            ctx.fill(tube, with: .color(brass))
            ctx.fill(ellipse(cx: rect.maxX - rect.width * 0.14, cy: rect.minY + rect.height * 0.07,
                             w: rect.width * 0.15, h: rect.height * 0.10),
                     with: .color(item.accent))
            ctx.fill(ellipse(cx: rect.midX, cy: rect.minY + rect.height * 0.52,
                             w: rect.width * 0.16, h: rect.width * 0.16),
                     with: .color(dark))
            ctx.fill(star(cx: rect.maxX - rect.width * 0.10, cy: rect.minY + rect.height * 0.30,
                          r: rect.width * 0.07),
                     with: .color(item.accent))
        default: // books and keepsakes share the shelf, not the things
            let frame = item.primary
            ctx.fill(Path(roundedRect: rect, cornerRadius: 6), with: .color(frame))
            let inner = rect.insetBy(dx: 6, dy: 6)
            ctx.fill(Path(inner), with: .color(item.secondary.opacity(0.55)))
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
                    ctx.fill(Path(CGRect(x: rect.minX + 3, y: base - 3,
                                         width: rect.width - 6, height: 6)),
                             with: .color(frame))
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
            ctx.fill(Path(roundedRect: book, cornerRadius: 2),
                     with: .color(colours[(i + seed * 2) % colours.count]))
            ctx.fill(Path(CGRect(x: book.minX + 2, y: book.minY + 5,
                                 width: book.width - 4, height: 2.4)),
                     with: .color(Color.white.opacity(0.75)))
        }
    }

    private static func keepsakes(_ ctx: inout GraphicsContext, in rect: CGRect,
                                  item: MolibooRoomItem, row: Int) {
        let base = rect.maxY - 3
        switch row {
        case 0:
            // A jar and two shells.
            ctx.fill(Path(roundedRect: CGRect(x: rect.minX + rect.width * 0.10,
                                              y: base - rect.height * 0.66,
                                              width: rect.width * 0.30, height: rect.height * 0.66),
                          cornerRadius: 7),
                     with: .color(item.accent.opacity(0.75)))
            ctx.fill(Path(CGRect(x: rect.minX + rect.width * 0.13, y: base - rect.height * 0.76,
                                 width: rect.width * 0.24, height: 6)),
                     with: .color(item.secondary))
            for t in [CGFloat(0.60), CGFloat(0.82)] {
                ctx.fill(ellipse(cx: rect.minX + rect.width * t, cy: base - rect.height * 0.16,
                                 w: rect.width * 0.20, h: rect.height * 0.30),
                         with: .color(Color(red: 0.96, green: 0.86, blue: 0.78)))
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
            // Stacked stones and one star.
            for (t, w) in [(CGFloat(0.14), CGFloat(0.40)), (0.36, 0.32), (0.56, 0.24)] {
                ctx.fill(ellipse(cx: rect.minX + rect.width * 0.30,
                                 cy: base - rect.height * t,
                                 w: rect.width * w, h: rect.height * 0.24),
                         with: .color(Color(red: 0.70, green: 0.70, blue: 0.72)))
            }
            ctx.fill(star(cx: rect.minX + rect.width * 0.76, cy: base - rect.height * 0.34,
                          r: rect.width * 0.15),
                     with: .color(Color(red: 0.98, green: 0.80, blue: 0.42)))
        }
    }

    private static func plant(_ ctx: inout GraphicsContext, cx: CGFloat, base: CGFloat,
                              size: CGFloat, leaf: Color, pot: Color) {
        for i in 0..<7 {
            let angle = CGFloat(i) / 6 * .pi - .pi
            let x = cx + cos(angle) * size * 0.34
            let y = base - size * 0.72 + sin(angle) * size * 0.18 - size * 0.18
            var stem = Path()
            stem.move(to: CGPoint(x: cx, y: base - size * 0.30))
            stem.addQuadCurve(to: CGPoint(x: x, y: y),
                              control: CGPoint(x: cx + (x - cx) * 0.3, y: base - size * 0.62))
            ctx.stroke(stem, with: .color(leaf.opacity(0.8)), lineWidth: 2.2)
            ctx.fill(ellipse(cx: x, cy: y, w: size * 0.34, h: size * 0.20),
                     with: .color(leaf.opacity(i.isMultiple(of: 2) ? 1 : 0.82)))
        }
        var potPath = Path()
        potPath.move(to: CGPoint(x: cx - size * 0.26, y: base - size * 0.34))
        potPath.addLine(to: CGPoint(x: cx + size * 0.26, y: base - size * 0.34))
        potPath.addLine(to: CGPoint(x: cx + size * 0.19, y: base))
        potPath.addLine(to: CGPoint(x: cx - size * 0.19, y: base))
        potPath.closeSubpath()
        ctx.fill(potPath, with: .color(pot))
        ctx.fill(Path(roundedRect: CGRect(x: cx - size * 0.29, y: base - size * 0.40,
                                          width: size * 0.58, height: size * 0.10),
                      cornerRadius: 3),
                 with: .color(pot.opacity(0.88)))
    }
}
