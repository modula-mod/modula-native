import SwiftUI

// Round 29: two new Board widgets.
// - Dice: tap to roll two 2D dice (one on the round size), with a tumble and the total.
// - Moon: today's moon phase drawn in 2D, % lit and days to the next full moon. On device, no data source.

// MARK: - Dice

enum BoardDice {
    /// Pip centres in unit space (0...1) for a die face.
    static func pips(_ value: Int) -> [CGPoint] {
        let l = 0.27, m = 0.5, h = 0.73
        switch value {
        case 1: return [CGPoint(x: m, y: m)]
        case 2: return [CGPoint(x: l, y: l), CGPoint(x: h, y: h)]
        case 3: return [CGPoint(x: l, y: l), CGPoint(x: m, y: m), CGPoint(x: h, y: h)]
        case 4: return [CGPoint(x: l, y: l), CGPoint(x: h, y: l), CGPoint(x: l, y: h), CGPoint(x: h, y: h)]
        case 5: return [CGPoint(x: l, y: l), CGPoint(x: h, y: l), CGPoint(x: m, y: m), CGPoint(x: l, y: h), CGPoint(x: h, y: h)]
        default: return [CGPoint(x: l, y: l), CGPoint(x: h, y: l), CGPoint(x: l, y: m), CGPoint(x: h, y: m), CGPoint(x: l, y: h), CGPoint(x: h, y: h)]
        }
    }

    static func roll<G: RandomNumberGenerator>(count: Int, using rng: inout G) -> [Int] {
        (0..<max(count, 1)).map { _ in Int.random(in: 1...6, using: &rng) }
    }
}

struct BoardDie: View {
    let value: Int
    let side: CGFloat

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: side * 0.22, style: .continuous)
                .fill(LinearGradient(colors: [.white, Color(white: 0.9)], startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay(RoundedRectangle(cornerRadius: side * 0.22, style: .continuous).strokeBorder(Color.black.opacity(0.08), lineWidth: 1))
                .shadow(color: .black.opacity(0.18), radius: side * 0.08, y: side * 0.05)
            ForEach(Array(BoardDice.pips(value).enumerated()), id: \.offset) { _, p in
                Circle()
                    .fill(Color.black.opacity(0.85))
                    .frame(width: side * 0.17, height: side * 0.17)
                    .position(x: p.x * side, y: p.y * side)
            }
        }
        .frame(width: side, height: side)
        .accessibilityHidden(true)
    }
}

struct BoardDiceFace: View {
    let size: BoardWidgetSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var values = [5, 2]
    @State private var spin = 0.0

    private var family: BoardFamily { BoardFamily(size) }
    private var shown: [Int] { family == .round ? [values[0]] : values }

    var body: some View {
        Button(action: roll) {
            Group {
                switch family {
                case .inline:
                    HStack(spacing: 10) {
                        Text("Dice").font(.system(size: 15, weight: .semibold)).fixedSize()
                        Spacer(minLength: 4)
                        dice(side: 28)
                        Text(verbatim: "\(shown.reduce(0, +))").font(.system(size: 20, weight: .bold, design: .rounded)).monospacedDigit()
                    }
                    .padding(.horizontal, 20)
                case .round:
                    dice(side: 56)
                default:
                    VStack(spacing: 8) {
                        if family == .wide { BoardFaceHeader(title: "Dice", symbol: "die.face.5", trailing: "Tap to roll") }
                        dice(side: family == .wide ? 50 : 46)
                            .frame(maxHeight: .infinity)
                        Text(verbatim: "Total \(shown.reduce(0, +))")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                            .contentTransition(.numericText())
                    }
                    .padding(BoardMetrics.padding)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(ModulaPressStyle(scale: 0.95, haptic: nil))
        .accessibilityLabel("Dice: \(shown.map(String.init).joined(separator: " and ")), total \(shown.reduce(0, +))")
        .accessibilityHint("Rolls the dice")
        .accessibilityIdentifier("board.dice.roll")
    }

    private func dice(side: CGFloat) -> some View {
        HStack(spacing: side * 0.3) {
            ForEach(Array(shown.enumerated()), id: \.offset) { index, value in
                BoardDie(value: value, side: side)
                    .rotationEffect(.degrees(index.isMultiple(of: 2) ? spin : -spin))
            }
        }
    }

    private func roll() {
        var rng = SystemRandomNumberGenerator()
        let next = BoardDice.roll(count: 2, using: &rng)
        HapticEngine.shared.play(.selection)
        withAnimation(reduceMotion ? nil : .spring(response: 0.45, dampingFraction: 0.62)) {
            values = next
            spin += 360
        }
    }
}

// MARK: - Moon phase

enum BoardMoon {
    static let synodicDays = 29.530588853
    /// Known new moon: 6 Jan 2000, 18:14 UTC.
    static let referenceNewMoon = Date(timeIntervalSince1970: 947_182_440)

    /// 0 = new, 0.5 = full, back to 1.
    static func fraction(at date: Date) -> Double {
        let days = date.timeIntervalSince(referenceNewMoon) / 86_400
        let age = days.truncatingRemainder(dividingBy: synodicDays)
        return (age < 0 ? age + synodicDays : age) / synodicDays
    }

    static func illumination(_ fraction: Double) -> Double { (1 - cos(2 * .pi * fraction)) / 2 }

    static func name(_ f: Double) -> String {
        switch f {
        case ..<0.0339: "New Moon"
        case ..<0.216: "Waxing Crescent"
        case ..<0.284: "First Quarter"
        case ..<0.466: "Waxing Gibbous"
        case ..<0.534: "Full Moon"
        case ..<0.716: "Waning Gibbous"
        case ..<0.784: "Last Quarter"
        case ..<0.9661: "Waning Crescent"
        default: "New Moon"
        }
    }

    static func daysToFull(_ f: Double) -> Int {
        let remaining = f < 0.5 ? 0.5 - f : 1.5 - f
        return Int((remaining * synodicDays).rounded())
    }
}

/// The lit part of the moon for a phase fraction (2D: limb half plus terminator half-ellipse).
struct BoardMoonLitShape: Shape {
    var fraction: Double

    var animatableData: Double {
        get { fraction }
        set { fraction = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let r = Double(min(rect.width, rect.height)) / 2
        let cx = Double(rect.midX), cy = Double(rect.midY)
        let k = cos(2 * Double.pi * fraction)
        let waxing = fraction < 0.5
        let limb: Double = waxing ? 1 : -1
        let terminator: Double = waxing ? k : -k
        let steps = 48
        var path = Path()
        for i in 0...steps {
            let t = -Double.pi / 2 + Double.pi * Double(i) / Double(steps)
            let point = CGPoint(x: cx + limb * r * cos(t), y: cy + r * sin(t))
            if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        for i in stride(from: steps, through: 0, by: -1) {
            let t = -Double.pi / 2 + Double.pi * Double(i) / Double(steps)
            path.addLine(to: CGPoint(x: cx + terminator * r * cos(t), y: cy + r * sin(t)))
        }
        path.closeSubpath()
        return path
    }
}

struct BoardMoonDisc: View {
    let fraction: Double
    let side: CGFloat

    var body: some View {
        ZStack {
            Circle().fill(Color.primary.opacity(0.12))
            BoardMoonLitShape(fraction: fraction)
                .fill(LinearGradient(colors: [Color(white: 0.98), Color(white: 0.82)], startPoint: .topLeading, endPoint: .bottomTrailing))
            // A few soft maria so it reads as the moon, clipped to the lit part.
            ZStack {
                Circle().fill(Color.black.opacity(0.07)).frame(width: side * 0.22).offset(x: -side * 0.12, y: -side * 0.1)
                Circle().fill(Color.black.opacity(0.06)).frame(width: side * 0.16).offset(x: side * 0.16, y: side * 0.12)
                Circle().fill(Color.black.opacity(0.05)).frame(width: side * 0.1).offset(x: side * 0.02, y: side * 0.24)
            }
            .mask(BoardMoonLitShape(fraction: fraction))
            Circle().strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5)
        }
        .frame(width: side, height: side)
        .shadow(color: .white.opacity(0.25 * BoardMoon.illumination(fraction)), radius: side * 0.12)
        .accessibilityHidden(true)
    }
}

struct BoardMoonFace: View {
    let size: BoardWidgetSize

    var body: some View {
        // Hourly is plenty for a moon phase.
        TimelineView(.periodic(from: .now, by: 3600)) { context in
            let f = BoardMoon.fraction(at: context.date)
            let name = BoardMoon.name(f)
            let lit = Text(verbatim: "\(Int((BoardMoon.illumination(f) * 100).rounded()))% lit")
            let toFull = BoardMoon.daysToFull(f)
            let fullText = toFull == 0 ? "Full moon tonight" : (toFull == 1 ? "Full moon tomorrow" : "Full moon in \(toFull) days")
            Group {
                switch BoardFamily(size) {
                case .inline:
                    HStack(spacing: 10) {
                        BoardMoonDisc(fraction: f, side: 26)
                        Text(name).font(.system(size: 15, weight: .semibold)).fixedSize()
                        Spacer(minLength: 4)
                        lit.font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 20)
                case .round:
                    BoardMoonDisc(fraction: f, side: 64)
                case .wide:
                    HStack(spacing: 16) {
                        BoardMoonDisc(fraction: f, side: 78)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(name).font(.system(size: 17, weight: .bold)).fixedSize(horizontal: false, vertical: true)
                            lit.font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary)
                            Text(fullText).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(BoardMetrics.padding)
                default:
                    VStack(spacing: 6) {
                        BoardMoonDisc(fraction: f, side: BoardFamily(size) == .square ? 58 : 110)
                            .frame(maxHeight: .infinity)
                        Text(name).font(.system(size: 14, weight: .bold)).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                        if BoardFamily(size) != .square {
                            Text(fullText).font(.system(size: 12)).foregroundStyle(.secondary)
                        }
                        lit.font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                    }
                    .padding(BoardMetrics.padding)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(name), \(Int((BoardMoon.illumination(f) * 100).rounded())) percent lit. \(fullText).")
        }
    }
}
