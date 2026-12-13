import SwiftUI

// The Moliboo home's scenes (2026-12-13). Seven original watercolour
// paintings in one storybook language, all 1120x2240, centre clear for
// the being and detail at the edges: the three shipped rooms plus a
// seaside cove, a woodland glade, a cosy cottage and a starlit hill.
// No characters, text or branding in any painting, and the four new
// ones together add under 1.9 MB. A scene is cosmetic and device-local
// (the resident store); nothing here is owned, priced or rare.
//
// Each painting carries the ground band measured on the actual art and
// the fraction inside it where a figure stands, so the home geometry
// can put the contact shadow on real ground in every scene instead of
// floating the being in front of a backdrop.

enum MolibooHomeScene: String, CaseIterable, Identifiable, Sendable {
    case studio, meadow, library, seaside, woodland, cosyHome, starlit

    var id: String { rawValue }

    var title: String {
        switch self {
        case .studio: "Studio"
        case .meadow: "Meadow"
        case .library: "Library"
        case .seaside: "Seaside"
        case .woodland: "Woodland"
        case .cosyHome: "Cosy home"
        case .starlit: "Starlit hill"
        }
    }

    var line: String {
        switch self {
        case .studio: "Shelves, plants and warm light"
        case .meadow: "Hills, blossom and floating isles"
        case .library: "Books and a tall window"
        case .seaside: "A quiet cove and a far lighthouse"
        case .woodland: "Old trees, ferns and a stream"
        case .cosyHome: "A fireplace and a round rug"
        case .starlit: "Moonlight, lanterns and stars"
        }
    }

    var assetName: String {
        switch self {
        case .studio: "MolibooHomeStudio"
        case .meadow: "MolibooHomeMeadow"
        case .library: "MolibooHomeLibrary"
        case .seaside: "MolibooHomeSeaside"
        case .woodland: "MolibooHomeWoodland"
        case .cosyHome: "MolibooHomeCosy"
        case .starlit: "MolibooHomeStarlit"
        }
    }

    /// Measured on the shipped art: Studio rug, Library rug, Meadow
    /// clearing, Seaside sand from the waterline, Woodland glade from
    /// the stream bank, Cosy rug, Starlit moonlit clearing.
    var groundBand: ClosedRange<CGFloat> {
        switch self {
        case .studio: 0.746...0.923
        case .library: 0.700...0.908
        case .meadow: 0.460...0.905
        case .seaside: 0.400...0.930
        case .woodland: 0.495...0.940
        case .cosyHome: 0.635...0.975
        case .starlit: 0.540...0.930
        }
    }

    var standingFraction: CGFloat {
        switch self {
        case .studio: 0.82
        case .library: 0.79
        case .meadow: 0.70
        case .seaside: 0.68
        case .woodland: 0.70
        case .cosyHome: 0.80
        case .starlit: 0.72
        }
    }

    var isIndoor: Bool { self == .studio || self == .library || self == .cosyHome }

    /// What drifts in this place. Scene-true only: no snow in the
    /// library, no rain invented from a clock, and no weather data is
    /// read anywhere -- the time of day is the device's own.
    enum Drift: Sendable { case dust, petals, seaSparkle, leaves, stars }
    var drift: Drift {
        switch self {
        case .studio, .library, .cosyHome: .dust
        case .meadow: .petals
        case .seaside: .seaSparkle
        case .woodland: .leaves
        case .starlit: .stars
        }
    }

    /// A gentle, honest light for the device's real time of day. The
    /// paintings keep their own colours; an outdoor scene at night is
    /// only a little deeper and cooler, a room a little warmer, and
    /// the starlit hill is already night so the clock never fakes a
    /// sunrise over it.
    func timeTint(_ period: MolibooTimeOfDay) -> (color: Color, opacity: Double) {
        if self == .starlit { return (.clear, 0) }
        switch period {
        case .morning, .afternoon: return (.clear, 0)
        case .evening:
            return isIndoor ? (Color(red: 1, green: 0.72, blue: 0.42), 0.08)
                            : (Color(red: 0.45, green: 0.30, blue: 0.55), 0.10)
        case .night:
            return isIndoor ? (Color(red: 0.20, green: 0.14, blue: 0.30), 0.14)
                            : (Color(red: 0.08, green: 0.12, blue: 0.32), 0.20)
        }
    }
}

/// One scene's drifting air: a single Canvas at 12 fps, at most
/// eighteen marks, paused outright unless the caller says the stage is
/// animating (foreground, on screen, not Low Power, not Reduce Motion).
/// A still frame under Reduce Motion is the painting itself, which is
/// already the whole scene -- particles add no meaning to lose.
struct MolibooSceneAmbience: View {
    let scene: MolibooHomeScene
    let period: MolibooTimeOfDay
    let animating: Bool

    static let count = 18

    var body: some View {
        ZStack {
            let tint = scene.timeTint(period)
            if tint.opacity > 0 { tint.color.opacity(tint.opacity) }
            if animating {
                TimelineView(.animation(minimumInterval: 1.0 / 12, paused: false)) { tl in
                    Canvas { ctx, size in
                        Self.draw(scene.drift, t: tl.date.timeIntervalSinceReferenceDate,
                                  in: &ctx, size: size)
                    }
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Deterministic marks: same instant, same air, no RNG anywhere.
    static func draw(_ drift: MolibooHomeScene.Drift, t: Double,
                     in ctx: inout GraphicsContext, size: CGSize) {
        guard size.width > 0, size.height > 0, t.isFinite else { return }
        for i in 0..<count {
            let fi = Double(i)
            let rx = (fi * 0.618_034).truncatingRemainder(dividingBy: 1)
            let ry = (fi * 0.377_964 + 0.13).truncatingRemainder(dividingBy: 1)
            switch drift {
            case .stars:
                let tw = 0.35 + 0.65 * abs(sin(t * 0.7 + fi * 1.7))
                let r = 1.2 + Double(i % 3) * 0.7
                let p = CGPoint(x: rx * size.width, y: ry * size.height * 0.42)
                ctx.fill(Path(ellipseIn: CGRect(x: p.x, y: p.y, width: r, height: r)),
                         with: .color(.white.opacity(tw)))
                if i % 5 == 0 { sparkle(&ctx, at: p, r: 5 * tw, color: .white.opacity(0.7 * tw)) }
            case .dust:
                let p = CGPoint(x: rx * size.width + sin(t * 0.18 + fi) * 14,
                                y: ry * size.height * 0.7 + cos(t * 0.14 + fi * 1.6) * 10)
                ctx.fill(Path(ellipseIn: CGRect(x: p.x, y: p.y, width: 2.4, height: 2.4)),
                         with: .color(Color(red: 1, green: 0.86, blue: 0.60)
                             .opacity(0.18 + 0.30 * abs(sin(t * 0.4 + fi)))))
            case .seaSparkle:
                // Light on the water, in the band the painting's sea sits.
                let tw = abs(sin(t * 0.9 + fi * 2.1))
                guard tw > 0.45 else { continue }
                let p = CGPoint(x: (0.18 + rx * 0.64) * size.width,
                                y: (0.16 + ry * 0.16) * size.height)
                sparkle(&ctx, at: p, r: 3 + 4 * tw, color: .white.opacity(0.75 * tw))
            case .petals, .leaves:
                let fall = (ry + t * 0.018 * (1 + Double(i % 3) * 0.35))
                    .truncatingRemainder(dividingBy: 1)
                let p = CGPoint(x: rx * size.width + sin(t * 0.6 + fi * 2.0) * 22,
                                y: fall * size.height * 0.78)
                var c = ctx
                c.translateBy(x: p.x, y: p.y)
                c.rotate(by: .degrees(sin(t * 0.8 + fi) * 50 + fi * 24))
                var leaf = Path()
                leaf.move(to: .zero)
                leaf.addQuadCurve(to: CGPoint(x: 9, y: 0), control: CGPoint(x: 4.5, y: -4))
                leaf.addQuadCurve(to: .zero, control: CGPoint(x: 4.5, y: 3))
                let colour = drift == .petals
                    ? Color(red: 0.98, green: 0.76, blue: 0.82).opacity(0.75)
                    : Color(red: 0.42, green: 0.62, blue: 0.34).opacity(0.65)
                c.fill(leaf, with: .color(colour))
            }
        }
    }

    nonisolated static func sparkle(_ ctx: inout GraphicsContext, at p: CGPoint,
                        r: Double, color: Color) {
        var path = Path()
        for i in 0..<8 {
            let a = Double(i) * .pi / 4
            let radius = i % 2 == 0 ? r : r * 0.28
            let point = CGPoint(x: p.x + cos(a) * radius, y: p.y + sin(a) * radius)
            if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        path.closeSubpath()
        ctx.fill(path, with: .color(color))
    }
}

/// The scene shelf, shared by Studio and anywhere a home is chosen.
/// Fixed card heights and a two-column grid, so choosing a scene never
/// moves the layout under a finger.
struct MolibooHomeScenePicker: View {
    let scene: MolibooHomeScene
    let onScene: (MolibooHomeScene) -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Scene").font(.headline).accessibilityAddTraits(.isHeader)
            Text("Where your Moliboo lives. Free, and you can change it any time.")
                .font(.caption).foregroundStyle(.secondary)
            LazyVGrid(columns: dynamicTypeSize.isAccessibilitySize
                        ? [GridItem(.flexible(), spacing: 12)]
                        : [GridItem(.flexible(), spacing: 12),
                           GridItem(.flexible(), spacing: 12)],
                      alignment: .leading, spacing: 12) {
                ForEach(MolibooHomeScene.allCases) { choice in
                    Button { onScene(choice) } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            GeometryReader { geo in
                                Image(choice.assetName)
                                    .resizable().interpolation(.high).scaledToFill()
                                    .frame(width: geo.size.width, height: geo.size.height + 60)
                                    .offset(y: -36).clipped()
                            }
                            .frame(height: 104)
                            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .stroke(scene == choice ? Color.accentColor : .clear, lineWidth: 2.4))
                            .overlay(alignment: .topTrailing) {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.title3)
                                    .foregroundStyle(Color.white, Color.accentColor)
                                    .padding(6)
                                    .opacity(scene == choice ? 1 : 0)
                                    .accessibilityHidden(true)
                            }
                            HStack(spacing: 5) {
                                Text(choice.title).font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.primary).lineLimit(1)
                                Text("Current").font(.caption2.weight(.bold))
                                    .foregroundStyle(Color.accentColor)
                                    .opacity(scene == choice ? 1 : 0)
                                    .accessibilityHidden(scene != choice)
                            }
                            Text(choice.line).font(.caption).foregroundStyle(.secondary)
                                .lineLimit(2, reservesSpace: true)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(choice.title). \(choice.line)")
                    .accessibilityIdentifier("world.wardrobe.scene.\(choice.rawValue)")
                    .accessibilityAddTraits(scene == choice ? [.isSelected] : [])
                }
            }
        }
    }
}
