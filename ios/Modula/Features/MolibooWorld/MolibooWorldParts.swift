import SwiftUI
import UIKit

/// Layered illustrated environment: sky, far + near hills with subtle scroll parallax, a mossy pedestal glow,
/// and one cheap particle layer per period (petals / motes / fireflies / stars). Particles are a single Canvas
/// redrawn by a 20 fps TimelineView that is paused unless `animating` — static when idle, backgrounded,
/// Low Power or Reduced Motion.
struct MolibooWorldBackdrop: View {
    let period: MolibooTimeOfDay
    let scrollY: CGFloat
    let animating: Bool

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            ZStack(alignment: .top) {
                LinearGradient(colors: period.sky, startPoint: .top, endPoint: .bottom)
                // Right of the character's head, below the header row: never behind the wordmark, ⋯ or the stats card.
                celestial.offset(x: w * 0.18, y: 122 - scrollY * 0.05)
                Hills(seed: 1, amplitude: 26).fill(period.ground.opacity(0.55))
                    .frame(height: h * 0.55).offset(y: h * 0.34 - scrollY * 0.12)
                Hills(seed: 2, amplitude: 34).fill(period.ground.opacity(0.85))
                    .frame(height: h * 0.55).offset(y: h * 0.42 - scrollY * 0.28)
                LinearGradient(colors: [.clear, Color.black.opacity(period.isDark ? 0.35 : 0.12)], startPoint: .center, endPoint: .bottom)
                TimelineView(.animation(minimumInterval: 1.0 / 20, paused: !animating)) { tl in
                    Canvas { ctx, size in
                        MolibooParticles.draw(period: period, t: tl.date.timeIntervalSinceReferenceDate, in: &ctx, size: size, scrollY: scrollY)
                    }
                }
                .allowsHitTesting(false)
            }
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
        .accessibilityIdentifier("world.backdrop.\(period.rawValue)")
    }

    @ViewBuilder private var celestial: some View {
        switch period {
        case .night: Circle().fill(Color(white: 0.96)).frame(width: 36).shadow(color: .white.opacity(0.6), radius: 18)
        case .evening: Circle().fill(Color(red: 1, green: 0.72, blue: 0.45)).frame(width: 70).blur(radius: 2).opacity(0.9)
        default: Circle().fill(Color(red: 1, green: 0.95, blue: 0.75)).frame(width: 64).shadow(color: .yellow.opacity(0.5), radius: 24)
        }
    }
}

struct Hills: Shape {
    let seed: Double
    let amplitude: CGFloat
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: 0, y: r.height))
        p.addLine(to: CGPoint(x: 0, y: amplitude))
        let steps = 24
        for i in 0...steps {
            let x = r.width * CGFloat(i) / CGFloat(steps)
            let y = amplitude + sin(Double(i) * 0.55 + seed * 1.7) * amplitude * 0.8 + sin(Double(i) * 1.3 + seed) * amplitude * 0.25
            p.addLine(to: CGPoint(x: x, y: y))
        }
        p.addLine(to: CGPoint(x: r.width, y: r.height))
        p.closeSubpath()
        return p
    }
}

enum MolibooParticles {
    static let count = 22
    static func draw(period: MolibooTimeOfDay, t: Double, in ctx: inout GraphicsContext, size: CGSize, scrollY: CGFloat) {
        for i in 0..<count {
            let fi = Double(i)
            let rx = (fi * 0.618).truncatingRemainder(dividingBy: 1)
            let ry = (fi * 0.377 + 0.13).truncatingRemainder(dividingBy: 1)
            switch period {
            case .night:
                let x = rx * size.width, y = ry * size.height * 0.55 - scrollY * 0.05
                let tw = 0.45 + 0.55 * abs(sin(t * 0.8 + fi))
                let r = 1.0 + (fi.truncatingRemainder(dividingBy: 3)) * 0.6
                ctx.fill(Path(ellipseIn: CGRect(x: x, y: y, width: r, height: r)), with: .color(.white.opacity(tw)))
            case .evening:
                let x = rx * size.width + sin(t * 0.5 + fi) * 14
                let y = size.height * (0.35 + ry * 0.4) + cos(t * 0.4 + fi * 1.3) * 10 - scrollY * 0.2
                let a = 0.35 + 0.65 * max(0, sin(t * 1.2 + fi * 2))
                ctx.fill(Path(ellipseIn: CGRect(x: x, y: y, width: 4, height: 4)), with: .color(Color(red: 1, green: 0.92, blue: 0.5).opacity(a)))
                ctx.fill(Path(ellipseIn: CGRect(x: x - 4, y: y - 4, width: 12, height: 12)), with: .color(Color(red: 1, green: 0.9, blue: 0.4).opacity(a * 0.2)))
            case .morning:
                let fall = (t * 0.03 + ry).truncatingRemainder(dividingBy: 1)
                let x = rx * size.width + sin(t * 0.7 + fi) * 18
                let y = fall * size.height * 0.8 - scrollY * 0.15
                var c = ctx
                c.translateBy(x: x, y: y); c.rotate(by: .radians(t * 0.6 + fi))
                c.fill(Path(ellipseIn: CGRect(x: -4, y: -2, width: 8, height: 4)), with: .color(Color(red: 1, green: 0.75, blue: 0.82).opacity(0.85)))
            case .afternoon:
                let x = rx * size.width + sin(t * 0.3 + fi) * 10
                let y = size.height * ry * 0.7 + cos(t * 0.25 + fi) * 8 - scrollY * 0.1
                ctx.fill(Path(ellipseIn: CGRect(x: x, y: y, width: 3, height: 3)), with: .color(.white.opacity(0.45)))
            }
        }
    }
}

/// The companion on its mossy pedestal. Uses the renderer's pre-rendered portrait (approved artwork: Pebble wears
/// the approved Signature Cap) with cheap SwiftUI transforms: breathing, irregular blink-squash, gaze tilt toward
/// the composer, tap bounce, thinking glow, sleepy dim + Zzz. Breathing runs only while `animating && stage.awake`.
struct MolibooStageCharacter: View {
    let characterID: String
    let emotion: MolibooEmotion
    let stage: MolibooStageState
    let animating: Bool
    let gaze: Double
    /// Presence S2 care reflection (§1.3): the bounce height in points
    /// (30 at full care energy, scaled down as care recedes) and the
    /// breathing-period multiplier (1.0 at full energy, slower when
    /// quieter). Defaults reproduce S1 exactly.
    var bounceHeight: CGFloat = 30
    var breathPeriodScale: Double = 1

    var body: some View {
        let live = animating && (stage.awake || stage.dozing)
        ZStack {
            softContactShadow.offset(y: 96)
            TimelineView(.animation(minimumInterval: 1.0 / 12, paused: !live)) { tl in
                let t = tl.date.timeIntervalSinceReferenceDate
                let breathPeriod = emotion.breathPeriod * breathPeriodScale
                let breath = live ? sin(t * 2 * .pi / breathPeriod) : 0
                let bob = live ? sin(t * 2 * .pi / (breathPeriod * 1.6)) * 4 : 0   // gentle idle float
                figure
                    .scaleEffect(x: 1 - breath * 0.012, y: 1 + breath * 0.022, anchor: .bottom)
                    .rotationEffect(.degrees(gaze * 6 + (emotion == .curious ? 4 : 0)), anchor: .bottom)
                    .offset(y: gaze * 6 - bob)
            }
            .keyframeAnimator(initialValue: 1.0, trigger: stage.blinkToken) { v, s in v.scaleEffect(x: 1, y: s, anchor: .bottom) } keyframes: { _ in
                CubicKeyframe(0.95, duration: 0.07); CubicKeyframe(1.0, duration: 0.09)
            }
            .keyframeAnimator(initialValue: 0.0, trigger: stage.bounceToken) { v, y in v.offset(y: y) } keyframes: { _ in
                SpringKeyframe(-bounceHeight, duration: 0.18, spring: .snappy); SpringKeyframe(0, duration: 0.45, spring: .bouncy)
            }
            // Squash before take-off, stretch in the air, squash on landing (cartoon squash-and-stretch).
            .keyframeAnimator(initialValue: CGSize(width: 1, height: 1), trigger: stage.bounceToken) { v, k in
                v.scaleEffect(x: k.width, y: k.height, anchor: .bottom)
            } keyframes: { _ in
                CubicKeyframe(CGSize(width: 1.10, height: 0.86), duration: 0.08)
                CubicKeyframe(CGSize(width: 0.92, height: 1.10), duration: 0.14)
                CubicKeyframe(CGSize(width: 1.0, height: 1.0), duration: 0.16)
                CubicKeyframe(CGSize(width: 1.08, height: 0.92), duration: 0.08)
                SpringKeyframe(CGSize(width: 1, height: 1), duration: 0.3, spring: .bouncy)
            }
            .overlay { MolibooTapBurst(token: stage.bounceToken, live: live) }
            .opacity(emotion == .sleepy ? 0.88 : 1)
            .saturation(emotion == .tired ? 0.7 : 1)
            if emotion == .sleepy {
                Text("z z").font(.title2.weight(.heavy)).foregroundStyle(.white.opacity(0.9))
                    .shadow(color: .black.opacity(0.2), radius: 3)
                    .offset(x: 84, y: -96)
            } else {
                speechBubble.offset(x: 92, y: -92)
            }
            // Emote pop: a little burst of hearts on happy/excited reactions.
            if emotion == .happy || emotion == .excited {
                ForEach(0..<3, id: \.self) { i in
                    Image(systemName: "heart.fill").font(.system(size: CGFloat(10 + i * 3))).foregroundStyle(.pink.opacity(0.9))
                        .offset(x: CGFloat(-70 + i * 18), y: CGFloat(-104 - i * 12))
                }
                .transition(.scale(scale: 0.2).combined(with: .opacity))
            }
        }
        .animation(animating ? .spring(response: 0.4, dampingFraction: 0.6) : nil, value: emotion)
        .accessibilityIdentifier("world.stage.\(emotion.rawValue)")
    }

    /// Heart speech bubble beside the head; shows the current emotion's symbol when it isn't a happy one.
    private var speechBubble: some View {
        let happy = emotion == .happy || emotion == .excited || emotion == .calm
        return Image(systemName: happy ? "heart.fill" : emotion.symbol)
            .font(.title3).foregroundStyle(happy ? AnyShapeStyle(.pink) : AnyShapeStyle(.indigo))
            .frame(width: 42, height: 38)
            .background(.white.opacity(0.92), in: BubbleShape())
            .shadow(color: .black.opacity(0.15), radius: 4, y: 2)
            .scaleEffect(emotion == .excited ? 1.15 : 1)
    }

    /// Soft contact shadow only — no moss rock / platform glow.
    private var softContactShadow: some View {
        Ellipse()
            .fill(Color.primary.opacity(0.10))
            .frame(width: 120, height: 18)
            // No blur — soft alpha ellipse is enough and much cheaper while the hero TimelineView runs.
            .accessibilityHidden(true)
    }

    @ViewBuilder private var figure: some View {
        let live = animating && (stage.awake || stage.dozing)
        if let img = MolibooPortrait.image(for: characterID) {
            Image(uiImage: img).resizable().interpolation(.high).antialiased(true).scaledToFit().frame(width: 230, height: 230)
                .shadow(color: .black.opacity(0.10), radius: 4, y: 2)
        } else if let kind = ModulaMascotKind(rawValue: characterID) {
            ModulaMascotFigure(kind: kind, pose: .still(), size: 110, outfit: MolibooOutfit.equipped(for: kind))
        } else {
            Image(systemName: "pawprint.fill").font(.system(size: 80))
        }
    }
}

// MARK: - Care UI (shared by Home and the Care sheet)

/// One need as a small glass ring: icon in the middle, label and a state word underneath.
struct MolibooNeedRing: View {
    let label: String
    let value: Double
    let symbol: String
    let tint: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        let v = min(1, max(0, value / 100))
        VStack(spacing: 6) {
            ZStack {
                Circle().stroke(Color.primary.opacity(0.08), lineWidth: 5)
                // The ring sweeps to its new value on the morph token
                // (Slice 2): the card's own state animates, the card
                // itself never crossfades.
                Circle().trim(from: 0, to: v)
                    .stroke(tint, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(MolibooMotionLanguage.resolve(.morph, reduceMotion: reduceMotion), value: v)
                Image(systemName: symbol).font(.footnote.weight(.semibold)).foregroundStyle(tint)
            }
            .frame(width: 46, height: 46)
            VStack(spacing: 1) {
                Text(label).font(.caption.weight(.semibold)).foregroundStyle(.primary)
                Text(Self.word(v)).font(.caption2).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label), \(Int(value)) percent, \(Self.word(v))")
    }
    static func word(_ v: Double) -> String { v >= 0.8 ? "Great" : v >= 0.6 ? "Good" : v >= 0.4 ? "Okay" : "Low" }
}

/// Mood · Energy · Clean · Full rings, the bond level badge with XP progress, and the daily streak / check-in.
struct MolibooStatusPanel: View {
    let state: MolibooCareState
    let life: MolibooLifeState
    let checkIn: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        let now = Date()
        let streak = life.currentStreak(at: now)
        let done = life.checkedIn(on: now)
        let metrics: [(String, Double, String, Color)] = [
            ("Mood", state.mood, "heart.fill", .pink),
            ("Energy", state.energy, "bolt.fill", Color(red: 0.95, green: 0.70, blue: 0.10)),
            ("Clean", state.cleanliness, "drop.fill", Color(red: 0.24, green: 0.62, blue: 0.90)),
            ("Full", 100 - state.hunger, "fork.knife", Color(red: 0.95, green: 0.55, blue: 0.30)),
        ]
        VStack(spacing: 16) {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                ForEach(metrics, id: \.0) { label, value, symbol, tint in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 6) {
                            Image(systemName: symbol)
                                .font(.caption.weight(.bold))
                                .foregroundStyle(tint)
                            Text(label)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Spacer(minLength: 0)
                            Text("\(Int(value.rounded()))%")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.primary)
                                .monospacedDigit()
                        }
                        GeometryReader { g in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.primary.opacity(0.08))
                                Capsule().fill(tint.gradient)
                                    .frame(width: max(6, g.size.width * max(0, min(1, value / 100))))
                                    .animation(MolibooMotionLanguage.resolve(.morph, reduceMotion: reduceMotion), value: value)
                            }
                        }
                        .frame(height: 5)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(Color(uiColor: .systemBackground).opacity(0.65),
                                in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.05), lineWidth: 0.75))
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(label) \(Int(value.rounded())) percent")
                }
            }
            HStack(spacing: ModulaSpacing.sm) {
                Text("Lv \(state.bondLevel)")
                    .font(.caption.weight(.bold)).monospacedDigit()
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(Capsule().fill(Color.orange.gradient))
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text("Bond").font(.caption.weight(.semibold))
                        Spacer()
                        Text("\(state.xpToNextLevel) XP to Lv \(state.bondLevel + 1)").font(.caption2).foregroundStyle(.secondary).monospacedDigit()
                    }
                    GeometryReader { g in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.primary.opacity(0.08))
                            // The bond bar fills on the morph token
                            // (Slice 2), like the rings above it.
                            Capsule().fill(Color.orange.gradient).frame(width: max(6, g.size.width * state.bondProgress))
                                .animation(MolibooMotionLanguage.resolve(.morph, reduceMotion: reduceMotion), value: state.bondProgress)
                        }
                    }
                    .frame(height: 6)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Bond level \(state.bondLevel), \(state.xpToNextLevel) XP to the next level")
            HStack(spacing: 10) {
                Image(systemName: "flame.fill").foregroundStyle(streak > 0 ? .orange : .secondary)
                Text(streak > 0 ? "\(streak)-day streak" : "Start a streak").font(.subheadline.weight(.semibold))
                Spacer()
                Button(action: checkIn) {
                    Text(done ? "Checked in" : "Check in").font(.footnote.weight(.semibold))
                        .padding(.horizontal, 14).frame(height: 32)
                        .modulaGlass(in: Capsule(), interactive: !done, tint: done ? nil : Color.orange.opacity(0.25))
                }
                .buttonStyle(.plain)
                .disabled(done)
                .accessibilityIdentifier("care.checkin")
                .accessibilityHint(done ? "Already checked in today" : "Daily check-in, adds bond")
            }
        }
        .padding(ModulaSpacing.md)
        .background(Color(uiColor: .secondarySystemGroupedBackground).opacity(0.82),
                    in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous)
            .strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.75))
        .accessibilityIdentifier("care.status")
    }
}

/// A large glass action tile: icon, title, effect line, or the cooldown while it recharges.
struct MolibooActionTile: View {
    let action: MolibooCareAction
    let remaining: TimeInterval
    let asleep: Bool
    let perform: () -> Void
    var body: some View {
        let cooling = remaining > 0
        let title = action == .nap && asleep ? "Wake" : action.title
        Button(action: perform) {
            VStack(spacing: 6) {
                Image(systemName: action == .nap && asleep ? "sun.max.fill" : action.symbol)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(Circle().fill(action.tint.gradient))
                    .opacity(cooling ? 0.45 : 1)
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.primary).lineLimit(1)
                Group {
                    if cooling {
                        Label(MolibooCareStore.short(remaining), systemImage: "hourglass")
                            .font(.caption2.weight(.semibold)).monospacedDigit()
                            .foregroundStyle(.secondary)
                    } else if action.effectIcons.isEmpty || (action == .nap && asleep) {
                        Text(action == .nap && asleep ? "Wake up" : "Studio")
                            .font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                    } else {
                        // Tiny stat chips instead of cramped "Full · +Energy" text.
                        HStack(spacing: 6) {
                            ForEach(action.effectIcons, id: \.symbol) { e in
                                HStack(spacing: 1) {
                                    Image(systemName: e.symbol).font(.system(size: 10, weight: .bold))
                                    Image(systemName: e.up ? "arrow.up" : "arrow.down").font(.system(size: 8, weight: .heavy))
                                }
                                .foregroundStyle(e.up ? action.tint : Color.secondary)
                            }
                        }
                    }
                }
                .lineLimit(1).frame(height: 14)
            }
            .frame(maxWidth: .infinity).frame(height: 116)
            .modulaGlass(in: RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous), interactive: true)
            .contentShape(RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(cooling ? "Ready in \(MolibooCareStore.short(remaining))" : action.effect)
        .accessibilityIdentifier("care.action.\(action.rawValue)")
    }
}

/// The action grid. Re-renders once a second only while something is cooling down.
struct MolibooActionGrid: View {
    let life: MolibooLifeState
    let asleep: Bool
    var columns = 3
    let perform: (MolibooCareAction) -> Void
    var body: some View {
        let cooling = MolibooCareAction.allCases.contains { life.remaining($0, at: Date()) > 0 }
        TimelineView(.periodic(from: .now, by: cooling ? 1 : 3600)) { ctx in
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: columns), spacing: 12) {
                ForEach(MolibooCareAction.allCases) { a in
                    MolibooActionTile(action: a, remaining: life.remaining(a, at: ctx.date), asleep: asleep) { perform(a) }
                }
            }
        }
    }
}

/// Recent moments: the last few things you did together.
struct MolibooMomentsList: View {
    let moments: [MolibooMoment]
    var limit = 4
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if moments.isEmpty {
                Text("Your moments together will show up here.").font(.footnote).foregroundStyle(.secondary).padding(ModulaSpacing.md)
            }
            ForEach(Array(moments.prefix(limit).enumerated()), id: \.element.id) { i, m in
                if i > 0 { Divider().padding(.leading, 52) }
                HStack(spacing: ModulaSpacing.sm) {
                    Image(systemName: m.symbol).font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                        .frame(width: 28, height: 28).background(Circle().fill(Color.primary.opacity(0.06)))
                    Text(m.text).font(.subheadline).foregroundStyle(.primary).lineLimit(1)
                    Spacer(minLength: 8)
                    Text(m.date, style: .relative).font(.caption2).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
                }
                .padding(.horizontal, ModulaSpacing.sm).padding(.vertical, 10)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .modulaGlass(in: RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous), interactive: false)
        .accessibilityIdentifier("care.moments")
    }
}

/// Care sheet: the same status, actions and moments as Home (one source of truth: `MolibooCareStore`),
/// with the pet small in the header. Uses the system Liquid Glass sheet background.
struct MolibooCareSheet: View {
    let characterID: String
    let name: String
    let care: MolibooCareStore
    /// True when the World shell presents this as its Care panel:
    /// the panel owns the chrome (title, close), so the content
    /// stands without its own NavigationStack.
    var embeddedInPanel = false
    let perform: (MolibooCareAction) -> Void

    var body: some View {
        if embeddedInPanel {
            content
        } else {
            NavigationStack {
                content
                    .navigationTitle("Care").navigationBarTitleDisplayMode(.inline)
            }
        }
    }

    private var content: some View {
        let s = care.state(for: characterID)
        let life = care.life(for: characterID)
        return ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(spacing: 14) {
                    if let img = MolibooPortrait.image(for: characterID) {
                        Image(uiImage: img).resizable().interpolation(.high).scaledToFit().frame(width: 72, height: 72)
                    }
                    VStack(alignment: .leading, spacing: ModulaSpacing.xxs) {
                        Text(name).font(.title2.weight(.bold))
                        Label(s.emotion.label, systemImage: s.emotion.symbol)
                            .font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                            .accessibilityIdentifier("care.feeling")
                    }
                    Spacer()
                }
                MolibooStatusPanel(state: s, life: life) { _ = care.checkIn(characterID, name: name) }
                Text("Activities").font(.headline)
                MolibooActionGrid(life: life, asleep: s.asleep, columns: 3, perform: perform)
                Text("Recent moments").font(.headline)
                MolibooMomentsList(moments: life.moments, limit: 6)
            }
            .padding(20)
        }
    }
}

/// One sticker pose: a real sprite clip, or a real rig pose in the
/// behaviour vocabulary. Nothing here is a repeated drawing behind a
/// different label.
struct MolibooStickerPose: Identifiable, Equatable {
    let id: String
    let title: String
    var state: MolibooSpriteState?
    var clips: [MolibooRigPlaying] = []
    var gaze: MolibooRigPoint?
}

/// The sticker catalogue, pure so the count is testable. Sprite bodies
/// (DNA v2) have twelve sprite clips. Rig bodies used to be offered
/// only Happy / Laughing / Shy -- three of the rig's real expressions,
/// in a sheet of void (Andrei's video, 2026-12-13) -- while every
/// bundled rig actually carries six expressions (smile, grin, laugh,
/// tease, shy, sleepy) and its own locomotion. Twelve rig stickers
/// come from those clips alone: the expressions, a curious gaze, the
/// family's own slow / fast / hop (a wisp glides, never walks), an
/// exploring stride at a different phase, and celebrating exactly as
/// the behaviour plan plays a milestone (jump + laugh). Still frames
/// use the readable times the stage itself holds under Reduce Motion.
enum MolibooStickerCatalogue {
    static let sprite: [MolibooStickerPose] = ([
        (.happy, "Happy"), (.wave, "Hello"), (.jump, "Jumping"),
        (.dance, "Dancing"), (.celebrate, "Celebrating"), (.tease, "Teasing"),
        (.tickle, "Tickled"), (.nuzzle, "Cuddled"), (.munch, "Eating"),
        (.run, "Running"), (.wakeStretch, "Waking up"), (.sleep, "Resting"),
    ] as [(MolibooSpriteState, String)]).map {
        MolibooStickerPose(id: $0.0.rawValue, title: $0.1, state: $0.0)
    }

    static func rig(words: AliveMolibooLocomotionWords) -> [MolibooStickerPose] {
        func pose(_ id: String, _ title: String, _ clips: [(String, Double)],
                  gaze: MolibooRigPoint? = nil) -> MolibooStickerPose {
            MolibooStickerPose(id: id, title: title,
                               clips: clips.map { MolibooRigPlaying(clip: $0.0, time: $0.1) },
                               gaze: gaze)
        }
        return [
            pose("smile", "Happy", [("idle", 0), ("smile", 0.4)]),
            pose("grin", "Grinning", [("idle", 0), ("grin", 0.4)]),
            pose("laugh", "Laughing", [("idle", 0), ("laugh", 0.125)]),
            pose("tease", "Teasing", [("idle", 0), ("tease", 0.3)]),
            pose("shy", "Shy", [("idle", 0), ("shy", 0.6)]),
            pose("curious", "Curious", [("idle", 0), ("smile", 0.4)],
                 gaze: MolibooRigPoint(x: 0.85, y: -0.15)),
            pose("slow", words.slow, [("walk", 0.18), ("smile", 0.4)]),
            pose("exploring", "Exploring", [("walk", 0.54), ("grin", 0.4)]),
            pose("fast", words.fast, [("run", 0.11), ("grin", 0.4)]),
            pose("hop", words.hop, [("jump", 0.35), ("smile", 0.4)]),
            pose("celebrating", "Celebrating", [("jump", 0.35), ("laugh", 0.125)]),
            pose("sleepy", "Resting", [("idle", 0), ("sleepy", 1.2)]),
        ]
    }
}

/// Stickers of the RESIDENT, drawn from their server DNA — never
/// catalogue art under the resident's name (A0 fix). Twelve real
/// poses on either body, in the outfit worn now: tap one to preview
/// it large, then copy it or share it through the system share sheet.
/// Still drawings, honestly: the frame Reduce Motion holds, never a
/// claim of animation the export does not carry.
struct MolibooStickerSheet: View {
    let resident: MolibooGenesisCompanion
    var outfit: ResidentOutfit = .bare
    /// The World's visit fence, when it opened this.
    var knownFocusOrDND = false
    /// The World's visit resolution: the stickers are only ever
    /// opened from a visit, so an unresolved one is passed as
    /// unresolved -- never the presentation Companion, and never
    /// the stored posture a pending pre-selection is not in.
    var visitMode: MolibooVisitModeResolution
    /// True when the World shell presents this as its Stickers
    /// panel: the panel owns the chrome (title, close), so the
    /// content stands without its own NavigationStack.
    var embeddedInPanel = false
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var fenceSession = MolibooSoundFenceSession()
    let notify: (String) -> Void
    private var soundFences: MolibooSoundFences {
        fenceSession.fences(registryID: resident.registryID, visitMode: visitMode,
                            knownFocusOrDND: knownFocusOrDND,
                            reduceMotion: reduceMotion,
                            sceneActive: scenePhase == .active)
    }
    @State private var selectedID: String?

    private var isSprite: Bool {
        MolibooResidentWardrobeOffering.spriteFamily(dna: resident.dna) != nil
    }
    private var stickers: [MolibooStickerPose] {
        isSprite ? MolibooStickerCatalogue.sprite
            : MolibooStickerCatalogue.rig(
                words: AliveMolibooResidentFigure.resolve(dna: resident.dna)?.words ?? .grounded)
    }
    private var selected: MolibooStickerPose {
        stickers.first { $0.id == selectedID } ?? stickers[0]
    }

    var body: some View {
        Group {
            if embeddedInPanel {
                content
            } else {
                NavigationStack {
                    content
                        .navigationTitle("\(resident.displayName) stickers").navigationBarTitleDisplayMode(.inline)
                }
            }
        }
        .task(id: app.auth.account?.accountId) {
            await fenceSession.load(client: app.client, accountID: app.auth.account?.accountId)
        }
    }

    private var content: some View {
        ScrollView {
                VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
                    if resident.dna == nil {
                        Text("Your Moliboo's DNA has not loaded, so no sticker is invented.")
                            .foregroundStyle(.secondary)
                            .frame(minHeight: 160, alignment: .topLeading)
                    } else {
                        preview
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 102), spacing: ModulaSpacing.gutter)],
                                  spacing: ModulaSpacing.gutter) {
                            ForEach(stickers) { sticker in
                                Button { selectedID = sticker.id } label: {
                                    VStack(spacing: 4) {
                                        art(sticker).frame(height: 104)
                                        Text(sticker.title)
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(.primary)
                                            .multilineTextAlignment(.center)
                                            .lineLimit(2, reservesSpace: true)
                                    }
                                    .padding(8)
                                    .frame(maxWidth: .infinity)
                                    .background(Color.primary.opacity(0.045),
                                                in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                                    .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous)
                                        .stroke(sticker.id == selected.id ? Color.accentColor : .clear,
                                                lineWidth: 2.4))
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(MolibooSpringPressStyle())
                                .accessibilityLabel("\(resident.displayName) \(sticker.title) sticker")
                                .accessibilityHint("Previews it, ready to copy or share")
                                .accessibilityAddTraits(sticker.id == selected.id ? [.isSelected] : [])
                                .accessibilityIdentifier("stickers.\(sticker.id)")
                            }
                        }
                        Text("Stickers wear the outfit worn now.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .padding()
                .frame(maxWidth: 720)
                .frame(maxWidth: .infinity)
        }
    }

    /// The chosen sticker, large, with the two real routes out:
    /// the pasteboard and the system share sheet. No in-app send
    /// route exists for a resident sticker yet, so none is shown.
    private var preview: some View {
        HStack(spacing: ModulaSpacing.sm) {
            // The DNA figure draws at 1.25x its size, so 100 fits the 132 frame.
            art(selected, figureSize: 100)
                .frame(width: 132, height: 132)
                .background(Color.primary.opacity(0.045),
                            in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            VStack(alignment: .leading, spacing: 8) {
                Text(selected.title).font(.headline)
                Button { copy(selected) } label: {
                    Label("Copy sticker", systemImage: "doc.on.doc")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.modulaPrimaryWide)
                .accessibilityIdentifier("stickers.copy")
                Button {
                    // A rendered image is an export, so it stays with
                    // iOS through the one system-sheet door; the dead
                    // activity-share view this used to wrap is gone.
                    if let image = render(selected) {
                        _ = PostSharing.presentSystemSheet(items: [image])
                    }
                } label: {
                    Label("Share…", systemImage: "square.and.arrow.up")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("stickers.share")
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("stickers.preview")
    }

    @ViewBuilder private func art(_ sticker: MolibooStickerPose, figureSize: CGFloat = 84) -> some View {
        if let dna = resident.dna,
           let figure = AliveMolibooResidentFigure.resolve(dna: dna),
           let identity = figure.style.identity, let state = sticker.state,
           let items = MolibooSpriteOutfit.resolve(outfit, family: identity.family) {
            // The clip's own still drawing — the frame Reduce Motion
            // holds — so every sticker is a different real pose.
            MolibooSpriteDressedView(
                look: MolibooSpriteAdapter.look(identity),
                pose: MolibooSpriteClips.pose(state: state, family: identity.family,
                                              at: 0, reduceMotion: true),
                itemIDs: items, drawsShadow: false)
                .accessibilityHidden(true)
        } else if let dna = resident.dna {
            MolibooGenesisDNAFigure(dna: dna, size: figureSize, outfit: outfit,
                                    poseClips: sticker.clips.isEmpty ? nil : sticker.clips,
                                    poseGaze: sticker.gaze)
        }
    }

    @MainActor private func render(_ sticker: MolibooStickerPose) -> UIImage? {
        let r = ImageRenderer(content: art(sticker, figureSize: 220).frame(width: 256, height: 256))
        r.scale = 2
        return r.uiImage
    }

    @MainActor private func copy(_ sticker: MolibooStickerPose) {
        if let img = render(sticker) {
            UIPasteboard.general.image = img; notify("\(sticker.title) sticker copied")
            MolibooSounds.play(.sticker, voice: MolibooVoice.derive(dna: resident.dna),
                               fences: soundFences)
        }
        else { notify("Couldn't make that sticker") }
    }
}

/// The resident's Studio door: the real wardrobe (wearables V2A), identity
/// and certificate. This wrapper owns scrolling, navigation, the store and
/// the certificate; the content view itself is explicit values only. The
/// old kind wardrobe is never applied to this being, and a catalogue
/// preview cannot reach this view.
struct MolibooResidentStudioView: View {
    let resident: MolibooGenesisCompanion
    /// The World's visit fence, when it opened this; Settings
    /// doors resolve the stored posture and server Focus in the
    /// fence session below.
    var knownFocusOrDND = false
    /// The World's visit resolution when it opened this -- an
    /// unresolved visit stays quiet here too, never the
    /// presentation Companion; nil (a Settings door, no visit)
    /// resolves the stored posture in the session.
    var visitMode: MolibooVisitModeResolution?
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var fenceSession = MolibooSoundFenceSession()
    @State private var wardrobe = MolibooResidentWardrobeStore.shared
    private var soundFences: MolibooSoundFences {
        fenceSession.fences(registryID: resident.registryID, visitMode: visitMode,
                            knownFocusOrDND: knownFocusOrDND,
                            reduceMotion: reduceMotion,
                            sceneActive: scenePhase == .active)
    }
    @State private var bounceToken = 0
    private var family: String {
        AliveMolibooResidentFigure.resolve(dna: resident.dna)?.rig.family ?? ""
    }
    private var spriteFamily: String? { MolibooResidentWardrobeOffering.spriteFamily(dna: resident.dna) }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: ModulaSpacing.md) {
                MolibooResidentWardrobeContent(
                    companion: resident,
                    outfit: wardrobe.outfit(registryID: resident.registryID, family: family, spriteFamily: spriteFamily),
                    scene: wardrobe.scene(registryID: resident.registryID),
                    focusOrDND: soundFences.focusOrDND,
                    soundFences: soundFences,
                    bounceToken: bounceToken,
                    onToggle: { item in
                        let worn = wardrobe.outfit(registryID: resident.registryID, family: family, spriteFamily: spriteFamily)
                            .items.values.contains(item.id)
                        wardrobe.toggle(piece: item, registryID: resident.registryID, family: family, spriteFamily: spriteFamily)
                        MolibooSounds.play(worn ? .undress : .dress,
                                           voice: MolibooVoice.derive(dna: resident.dna),
                                           fences: soundFences)
                    },
                    onApplyLook: {
                        wardrobe.apply(outfit: $0, registryID: resident.registryID, family: family, spriteFamily: spriteFamily)
                        MolibooSounds.play(.dress, voice: MolibooVoice.derive(dna: resident.dna),
                                           fences: soundFences)
                    },
                    onScene: { wardrobe.setScene($0, registryID: resident.registryID) },
                    onNatural: {
                        wardrobe.clearItems(registryID: resident.registryID)
                        MolibooSounds.play(.undress, voice: MolibooVoice.derive(dna: resident.dna),
                                           fences: soundFences)
                    },
                    onSeeItMove: { bounceToken += 1 })
                MolibooGenesisCertificateEntry(characterID: resident.registryID)
            }
            .padding(ModulaSpacing.lg)
            .frame(maxWidth: 860)
            .frame(maxWidth: .infinity)
        }
        .background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
        .navigationTitle("Studio").navigationBarTitleDisplayMode(.large)
        .accessibilityIdentifier("world.resident.studio")
        .task(id: app.auth.account?.accountId) {
            await fenceSession.load(client: app.client, accountID: app.auth.account?.accountId)
        }
    }
}

/// A real resident picture: the DNA figure, copied as an image.
struct MolibooResidentPhotoView: View {
    let resident: MolibooGenesisCompanion
    @State private var copied = false
    @State private var wardrobe = MolibooResidentWardrobeStore.shared
    private var picture: some View {
        ZStack {
            Color(uiColor: .secondarySystemBackground)
            if let dna = resident.dna {
                MolibooGenesisDNAFigure(
                    dna: dna, size: 220,
                    outfit: wardrobe.outfit(
                        registryID: resident.registryID,
                        family: AliveMolibooResidentFigure.resolve(dna: dna)?.rig.family ?? "",
                        spriteFamily: MolibooResidentWardrobeOffering.spriteFamily(dna: dna)))
            }
        }
    }
    var body: some View {
        VStack(spacing: ModulaSpacing.md) {
            picture.frame(height: 320).clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            Text(resident.displayName).font(.headline)
            Button(copied ? "Copied" : "Copy picture") {
                let r = ImageRenderer(content: picture.frame(width: 512, height: 512)); r.scale = 2
                if let img = r.uiImage { UIPasteboard.general.image = img; copied = true }
            }
            .buttonStyle(.modulaPrimary).disabled(resident.dna == nil)
        }
        .padding(ModulaSpacing.lg)
        .navigationTitle("Photo").navigationBarTitleDisplayMode(.inline)
    }
}

/// Rounded speech bubble with a small tail at the bottom-left.
struct BubbleShape: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path(roundedRect: CGRect(x: r.minX, y: r.minY, width: r.width, height: r.height - 6), cornerRadius: min(r.width, r.height) * 0.42)
        p.move(to: CGPoint(x: r.minX + r.width * 0.22, y: r.maxY - 8))
        p.addLine(to: CGPoint(x: r.minX + r.width * 0.12, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX + r.width * 0.38, y: r.maxY - 8))
        p.closeSubpath()
        return p
    }
}

/// Reaction particles: a ring of sparkles that bursts out of the character on each tap (no-op when not live).
struct MolibooTapBurst: View {
    let token: Int
    let live: Bool
    var body: some View {
        ZStack {
            ForEach(0..<8, id: \.self) { i in
                Image(systemName: i % 2 == 0 ? "sparkle" : "heart.fill")
                    .font(.system(size: i % 2 == 0 ? 14 : 10, weight: .bold))
                    .foregroundStyle(i % 2 == 0 ? Color.yellow : Color.pink)
                    .keyframeAnimator(initialValue: 0.0, trigger: token) { v, p in
                        let a = Double(i) / 8 * 2 * .pi
                        return v.offset(x: cos(a) * 110 * p, y: sin(a) * 90 * p - 30)
                            .opacity(live && p > 0.01 && p < 0.99 ? 1 - p * 0.8 : 0)
                            .scaleEffect(0.6 + p * 0.6)
                    } keyframes: { _ in
                        CubicKeyframe(0.0, duration: 0.01); CubicKeyframe(1.0, duration: 0.6)
                    }
            }
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}

// MARK: - Family naming & picker chrome

extension MolibooFamily {
    /// Consistent family title ("The Originals", "The Angels", "The Underground", …) derived from the case, so
    /// families added later (e.g. Legends) are named the same way without another switch.
    var displayTitle: String { "The " + rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
}

/// Family title in the Moliboos display style. No Moliboos font ships (the wordmark is vector artwork), so this
/// mirrors `MoliboosWordmark`'s treatment: a heavy rounded face, accent fill and a soft top highlight in light
/// mode, pastel-bright in dark. Used only for family titles; app fonts are unchanged elsewhere.
struct MolibooFamilyTitle: View {
    let text: String
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    var body: some View {
        let label = Text(text).font(.system(.title2, design: .rounded, weight: .black)).lineLimit(1).minimumScaleFactor(0.8)
        label
            .foregroundStyle(scheme == .dark ? AnyShapeStyle(Color(red: 1.0, green: 0.72, blue: 0.80)) : AnyShapeStyle(.tint))
            .overlay {
                if !reduceTransparency && scheme != .dark {
                    LinearGradient(colors: [.white.opacity(0.38), .white.opacity(0)], startPoint: .top, endPoint: .center)
                        .mask(label)
                        .allowsHitTesting(false)
                }
            }
            .accessibilityAddTraits(.isHeader)
    }
}

// Round 20: MolibooProgressiveHeaderBlur was replaced by the shared `ModulaEdgeBlur`.

// MARK: - Daily goals + week strip

/// Today's care goals as a progress ring with four chips, plus the last seven check-in days.
struct MolibooGoalsCard: View {
    let life: MolibooLifeState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        let now = Date()
        let goals = life.goals(on: now)
        let done = goals.filter(\.done).count
        let week = life.week(ending: now)
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                ZStack {
                    Circle().stroke(Color.primary.opacity(0.08), lineWidth: 7)
                    Circle().trim(from: 0, to: CGFloat(done) / CGFloat(max(goals.count, 1)))
                        .stroke(Color.green.gradient, style: StrokeStyle(lineWidth: 7, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Text("\(done)/\(goals.count)").font(.caption.weight(.bold)).monospacedDigit()
                        .contentTransition(.numericText())
                }
                .frame(width: 52, height: 52)
                VStack(alignment: .leading, spacing: 3) {
                    Text(done == goals.count ? "All care goals done!" : "Today's care goals").font(.subheadline.weight(.semibold))
                    Text(done == goals.count ? "Come back tomorrow for new ones." : "Feed, play, bath and cuddle once today.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                ForEach(goals) { g in
                    HStack(spacing: 7) {
                        Image(systemName: g.done ? "checkmark.circle.fill" : g.action.symbol)
                            .font(.caption.weight(.bold))
                            .foregroundStyle(g.done ? Color.green : Color.secondary)
                            .contentTransition(ModulaEffectGate.reduceMotion(reduceMotion) ? .identity : .symbolEffect(.replace))
                        Text(g.action.title)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(g.done ? Color.primary : Color.secondary)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(g.done ? Color.green.opacity(0.10) : Color(uiColor: .systemBackground).opacity(0.65))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(g.done ? Color.green.opacity(0.24) : Color.primary.opacity(0.05), lineWidth: 0.75)
                    )
                    .accessibilityLabel("\(g.action.title), \(g.done ? "done" : "not done yet")")
                }
            }
            HStack(spacing: 0) {
                ForEach(week) { d in
                    VStack(spacing: ModulaSpacing.xxs) {
                        Text(d.date.formatted(.dateTime.weekday(.narrow))).font(.caption2).foregroundStyle(.secondary)
                        Image(systemName: d.checked ? "flame.fill" : "circle")
                            .font(.system(size: d.checked ? 15 : 9, weight: .semibold))
                            .foregroundStyle(d.checked ? Color.orange : Color.secondary.opacity(0.5))
                            .frame(height: 18)
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(d.date.formatted(.dateTime.weekday(.wide))), \(d.checked ? "checked in" : "no check-in")")
                }
            }
        }
        .padding(ModulaSpacing.md)
        .background(Color(uiColor: .secondarySystemGroupedBackground).opacity(0.82),
                    in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous)
            .strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.75))
        .animation(reduceMotion ? nil : .spring(response: 0.45, dampingFraction: 0.75), value: done)
        .accessibilityIdentifier("care.goals")
    }
}

// MARK: - Feelings

struct MolibooFeelingRow: View {
    let select: (MolibooFeeling) -> Void
    @State private var picked: MolibooFeeling?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(MolibooCareStore.feelingsKey) private var feelingsRaw = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            row
            week
        }
    }

    /// Your last seven days of feelings as a little emoji strip (empty days show a dot).
    @ViewBuilder private var week: some View {
        let map = MolibooFeeling.parse(feelingsRaw)
        if !map.isEmpty {
            let now = Date()
            HStack(spacing: 0) {
                ForEach(0..<7, id: \.self) { i in
                    let day = Calendar.current.date(byAdding: .day, value: i - 6, to: now) ?? now
                    let f = map[MolibooFeeling.dayKey(day)]
                    VStack(spacing: 3) {
                        Text(f?.emoji ?? "·").font(.system(size: f == nil ? 16 : 20)).foregroundStyle(.secondary)
                            .frame(height: 24)
                            .transition(.scale.combined(with: .opacity))
                        Text(day.formatted(.dateTime.weekday(.narrow))).font(.caption2).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(day.formatted(.dateTime.weekday(.wide))): \(f?.label ?? "no entry")")
                }
            }
            .padding(.vertical, ModulaSpacing.xs)
            .modulaGlass(in: RoundedRectangle(cornerRadius: ModulaRadius.medium, style: .continuous), interactive: false)
            .animation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.7), value: feelingsRaw)
            .accessibilityIdentifier("care.feelings.week")
        }
    }

    private var row: some View {
        HStack(spacing: ModulaSpacing.xs) {
            ForEach(MolibooFeeling.allCases) { f in
                Button {
                    withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.55)) { picked = f }
                    select(f)
                } label: {
                    VStack(spacing: ModulaSpacing.xxs) {
                        Text(f.emoji).font(.system(size: 28)).scaleEffect(picked == f ? 1.18 : 1)
                        Text(f.label).font(.caption2.weight(.semibold)).foregroundStyle(picked == f ? .primary : .secondary)
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 10)
                    .modulaGlass(in: RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous), interactive: true)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("I feel \(f.label.lowercased())")
                .accessibilityAddTraits(picked == f ? .isSelected : [])
            }
        }
        .accessibilityIdentifier("care.feelings")
    }
}

// MARK: - Mini-games (2D)

enum MolibooMiniGame: String, Identifiable, CaseIterable {
    case treats, match
    var id: String { rawValue }
    var title: String { self == .treats ? "Treat Catch" : "Memory Match" }
    var subtitle: String { self == .treats ? "Tap treats before they land" : "Find the six pairs" }
    var symbol: String { self == .treats ? "carrot.fill" : "square.grid.3x3.fill" }
    var tint: Color { self == .treats ? Color(red: 0.96, green: 0.58, blue: 0.42) : Color(red: 0.45, green: 0.45, blue: 0.85) }
    var bestKey: String { "moliboo.game.best.\(rawValue)" }
}

struct MolibooGamesRow: View {
    let open: (MolibooMiniGame) -> Void
    var body: some View {
        HStack(spacing: ModulaSpacing.sm) {
            ForEach(MolibooMiniGame.allCases) { g in
                Button { open(g) } label: {
                    HStack(spacing: 10) {
                        Image(systemName: g.symbol).font(.headline).foregroundStyle(.white)
                            .frame(width: 38, height: 38).background(Circle().fill(g.tint.gradient))
                        VStack(alignment: .leading, spacing: ModulaSpacing.hairline) {
                            Text(g.title).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                            Text(g.subtitle).font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(ModulaSpacing.sm).frame(maxWidth: .infinity, minHeight: 72)
                    .modulaGlass(in: RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous), interactive: true)
                }
                .buttonStyle(ModulaPressStyle(scale: 0.96))
                .accessibilityIdentifier("care.game.\(g.rawValue)")
            }
        }
    }
}

/// Shared chrome: title, live score, result card with best score and a black/white Done button.
private struct MolibooGameChrome<Content: View>: View {
    let game: MolibooMiniGame
    let status: String
    let finished: Bool
    let resultLine: String
    let finish: () -> Void
    let restart: () -> Void
    @ViewBuilder let content: Content
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(spacing: 14) {
            HStack {
                Text(game.title).font(.title3.weight(.bold))
                Spacer()
                Text(status).font(.subheadline.weight(.semibold)).monospacedDigit().contentTransition(.numericText())
            }
            ZStack {
                content.opacity(finished ? 0.25 : 1).allowsHitTesting(!finished)
                if finished {
                    VStack(spacing: ModulaSpacing.sm) {
                        Text(resultLine).font(.headline).multilineTextAlignment(.center)
                        HStack(spacing: 10) {
                            Button("Play again", action: restart)
                                .font(.subheadline.weight(.semibold)).padding(.horizontal, ModulaLayout.contentInset).frame(height: 44)
                                .modulaGlass(in: Capsule(), interactive: true)
                            Button { finish(); dismiss() } label: {
                                Text("Done").font(.subheadline.weight(.semibold)).foregroundStyle(Color(uiColor: .systemBackground))
                                    .padding(.horizontal, 22).frame(height: 44).background(Capsule().fill(Color.primary))
                            }
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(20)
                    .modulaGlass(in: RoundedRectangle(cornerRadius: ModulaRadius.large, style: .continuous), interactive: false)
                    .transition(.scale(scale: 0.9).combined(with: .opacity))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(20)
        .animation(.spring(response: 0.4, dampingFraction: 0.8), value: finished)
    }
}

private struct FallingTreat: Identifiable {
    let id = UUID()
    let x: CGFloat
    let born: Date
    let duration: Double
    let symbol: String
    /// About one in ten treats is a golden star worth 3 (falls a little faster).
    var golden = false
    var points: Int { golden ? 3 : 1 }
}

/// Tap falling treats for 20 seconds. Under Reduce Motion treats pop in place and fade instead of falling.
struct MolibooTreatCatchGame: View {
    let finish: (Int) -> Void
    @AppStorage(MolibooMiniGame.treats.bestKey) private var best = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var treats: [FallingTreat] = []
    @State private var score = 0
    @State private var started = Date()
    @State private var running = true
    @State private var round = 0
    /// Set when the round beats the stored best (a tie with the old best is not "New best!").
    @State private var newBest = false
    private static let length: Double = 20
    private static let symbols = ["carrot.fill", "birthday.cake.fill", "leaf.fill", "star.fill", "heart.fill"]

    var body: some View {
        MolibooGameChrome(game: .treats, status: "\(score) caught", finished: !running,
                          resultLine: newBest ? "New best! \(score) treats" : "\(score) treats · best \(best)",
                          finish: { finish(score) }, restart: restart) {
            GeometryReader { g in
                TimelineView(.animation(minimumInterval: 1.0 / 60, paused: !running)) { ctx in
                    let left = max(0, Self.length - ctx.date.timeIntervalSince(started))
                    ZStack(alignment: .topLeading) {
                        Capsule().fill(Color.primary.opacity(0.08)).frame(height: 4)
                            .overlay(alignment: .leading) {
                                Capsule().fill(Color.primary).frame(width: g.size.width * left / Self.length, height: 4)
                            }
                        ForEach(treats) { t in
                            let p: Double = min(1, ctx.date.timeIntervalSince(t.born) / t.duration)
                            let y: CGFloat = reduceMotion ? restingY(t, height: g.size.height) : 30 + CGFloat(p) * (g.size.height - 30)
                            Button { catchTreat(t) } label: {
                                Image(systemName: t.symbol).font(.system(size: t.golden ? 34 : 30, weight: .semibold))
                                    .foregroundStyle(t.golden ? Color(red: 1.0, green: 0.78, blue: 0.22).gradient : Color(red: 0.96, green: 0.58, blue: 0.42).gradient)
                                    .shadow(color: t.golden ? Color(red: 1.0, green: 0.78, blue: 0.22).opacity(0.7) : .clear, radius: t.golden ? 8 : 0)
                                    .frame(width: 56, height: 56).contentShape(Circle())
                            }
                            .buttonStyle(.plain)
                            .opacity(reduceMotion ? 1 - p : 1)
                            .position(x: t.x * (g.size.width - 56) + 28, y: y)
                            .accessibilityLabel(t.golden ? "Golden treat, 3 points" : "Treat")
                        }
                    }
                }
            }
            .clipped()
        }
        .task(id: round) { await spawnLoop() }
    }

    /// Reduce Motion: a fixed spot derived from the treat's x, so it pops in place.
    private func restingY(_ t: FallingTreat, height: CGFloat) -> CGFloat {
        let band = (t.x * 7).truncatingRemainder(dividingBy: 1)
        return 50 + band * max(0, height - 100)
    }

    private func catchTreat(_ t: FallingTreat) {
        guard running, let i = treats.firstIndex(where: { $0.id == t.id }) else { return }
        treats.remove(at: i)
        // In the catch, not on `score`: restarting a round (score = 0) must not tick.
        HapticEngine.shared.play(t.golden ? .success : .lightImpact)
        withAnimation(reduceMotion ? nil : .snappy) { score += t.points }
    }

    private func spawnLoop() async {
        while running && !Task.isCancelled {
            let elapsed = Date().timeIntervalSince(started)
            if elapsed >= Self.length {
                running = false; treats.removeAll()
                newBest = score > best
                if newBest { best = score }
                return
            }
            let now = Date()
            treats.removeAll { now.timeIntervalSince($0.born) > $0.duration }
            // Gets a little faster as the round goes on.
            let duration = max(1.4, 2.8 - elapsed * 0.06) * (reduceMotion ? 0.8 : 1)
            let golden = Int.random(in: 0..<10) == 0
            treats.append(FallingTreat(x: .random(in: 0...1), born: now, duration: golden ? duration * 0.8 : duration,
                                       symbol: golden ? "star.circle.fill" : (Self.symbols.randomElement() ?? "star.fill"), golden: golden))
            try? await Task.sleep(for: .milliseconds(Int(max(380, 700 - elapsed * 15))))
        }
    }

    private func restart() {
        treats = []; score = 0; started = Date(); running = true; newBest = false; round += 1
    }
}

/// Six pairs on a 4×3 grid; cards flip with a flat horizontal squash (2D, no perspective).
struct MolibooMemoryGame: View {
    let finish: (Int) -> Void
    @AppStorage(MolibooMiniGame.match.bestKey) private var bestMoves = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var cards: [String] = Self.deal()
    @State private var faceUp: Set<Int> = []
    @State private var matched: Set<Int> = []
    @State private var moves = 0
    @State private var busy = false
    @State private var newBest = false
    /// Bumped on restart so a pending flip-back from the previous deal can't touch the new one.
    @State private var dealID = 0
    private static let symbols = ["carrot.fill", "heart.fill", "star.fill", "moon.fill", "leaf.fill", "music.note"]
    private static func deal() -> [String] { (symbols + symbols).shuffled() }
    private var done: Bool { matched.count == cards.count }
    /// Score for the care reward: 10 for a perfect 6-move game, minus one per extra move (min 1).
    private var score: Int { max(1, 10 - max(0, moves - 6)) }

    var body: some View {
        MolibooGameChrome(game: .match, status: "\(moves) moves", finished: done,
                          resultLine: newBest ? "New best! \(moves) moves" : "\(moves) moves · best \(bestMoves)",
                          finish: { finish(score) }, restart: restart) {
            LazyVGrid(columns: ModulaGrid.columns(3, spacing: ModulaSpacing.gutter), spacing: ModulaSpacing.gutter) {
                ForEach(cards.indices, id: \.self) { i in
                    let up = faceUp.contains(i) || matched.contains(i)
                    Button { flip(i) } label: {
                        ZStack {
                            RoundedRectangle(cornerRadius: ModulaRadius.medium, style: .continuous)
                                .fill(up ? AnyShapeStyle(Color.primary.opacity(0.06)) : AnyShapeStyle(Color(red: 0.45, green: 0.45, blue: 0.85).gradient))
                            Image(systemName: up ? cards[i] : "questionmark")
                                .font(.system(size: 26, weight: .semibold))
                                .foregroundStyle(up ? AnyShapeStyle(Color.primary) : AnyShapeStyle(Color.white.opacity(0.85)))
                        }
                        .aspectRatio(0.8, contentMode: .fit)
                        .scaleEffect(x: up ? 1 : 0.98, y: 1)
                        .opacity(matched.contains(i) ? 0.55 : 1)
                    }
                    .buttonStyle(.plain)
                    .disabled(up || busy)
                    .accessibilityLabel(up ? cards[i].replacingOccurrences(of: ".fill", with: "") : "Hidden card \(i + 1)")
                }
            }
            .animation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.7), value: faceUp)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: matched)
        }
    }

    private func flip(_ i: Int) {
        guard !busy, !faceUp.contains(i), !matched.contains(i) else { return }
        faceUp.insert(i)
        guard faceUp.count == 2 else { return }
        moves += 1
        let pair = Array(faceUp)
        if cards[pair[0]] == cards[pair[1]] {
            matched.formUnion(pair); faceUp.removeAll(); HapticEngine.shared.play(.success)
            if done, bestMoves == 0 || moves < bestMoves { newBest = true; bestMoves = moves }
        } else {
            busy = true
            let current = dealID
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(750))
                guard current == dealID else { return }
                faceUp.removeAll(); busy = false
            }
        }
    }

    private func restart() {
        cards = Self.deal(); faceUp = []; matched = []; moves = 0; busy = false; newBest = false; dealID += 1
    }
}

// MARK: - Inventory (first-class, 2026-12-13)
//
// Andrei asked where the inventory was; it was behind a game flag.
// This is the real bag: server-owned rows from GET /v1/moliboo/inventory
// (owned only — a free catalogue row is never claimed as owned, and no
// rarity, price or currency is shown), the local look honestly labelled
// as worn on this iPhone, the bundled scenes, and the certificate.
// Scrolls and enhancements have no server rows yet (server #463 is an
// open draft), so those shelves say exactly that instead of showing
// invented items. Nothing here grants, buys or equips.

struct MolibooBagView: View {
    let resident: MolibooGenesisCompanion
    let client: GreenfieldClient
    let accountID: String?
    let outfit: ResidentOutfit
    let scene: MolibooHomeScene
    let family: String
    @State private var owned: [MolibooInventoryEntry]?
    @State private var bagAttempt = 0
    @State private var loadFailed = false
    @State private var shelf = "All"
    @State private var showSearch = false
    @State private var searchText = ""
    @Namespace private var invShelfNS
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    private let shelves = ["All", "Worn", "Wardrobe", "Scenes", "Certificates"]

    private var spriteFamily: String? { MolibooResidentWardrobeOffering.spriteFamily(dna: resident.dna) }
    private var offered: [MolibooWardrobePiece] {
        MolibooResidentWardrobeOffering.pieces(rigFamily: family, spriteFamily: spriteFamily)
    }
    private var worn: [MolibooWardrobePiece] {
        let clean = MolibooResidentWardrobeOffering.sanitised(outfit, rigFamily: family, spriteFamily: spriteFamily)
        return offered.filter { clean.items[$0.slot] == $0.id }.sorted { $0.name < $1.name }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: ModulaSpacing.md) {
                hero
                if showSearch {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        TextField("Search bag…", text: $searchText)
                            .font(.subheadline)
                        if !searchText.isEmpty {
                            Button { searchText = "" } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(Color(uiColor: .secondarySystemGroupedBackground), in: Capsule())
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }
                ModulaGlassGroup(spacing: 6) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(shelves, id: \.self) { name in
                                let active = shelf == name
                                Button {
                                    HapticEngine.shared.play(.selection)
                                    withAnimation(.spring(response: 0.34, dampingFraction: 0.82)) {
                                        shelf = name
                                    }
                                } label: {
                                    Text(name)
                                        .font(.subheadline.weight(active ? .bold : .medium))
                                        .foregroundStyle(active ? Color(uiColor: .systemBackground) : Color.primary.opacity(0.78))
                                        .lineLimit(1)
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 8)
                                        .background {
                                            if active {
                                                Capsule()
                                                    .fill(Color.primary)
                                                    .matchedGeometryEffect(id: "inv.shelf.active", in: invShelfNS)
                                            } else {
                                                Capsule()
                                                    .fill(Color.primary.opacity(0.08))
                                            }
                                        }
                                }
                                .buttonStyle(ModulaPressStyle(scale: 0.95, haptic: nil))
                                .frame(minHeight: 40)
                                .accessibilityAddTraits(active ? [.isSelected] : [])
                                .accessibilityIdentifier("world.inventory.shelf.\(name.lowercased())")
                            }
                        }
                        .padding(3)
                    }
                }
                .mask(
                    LinearGradient(
                        stops: [
                            .init(color: .black, location: 0.0),
                            .init(color: .black, location: 0.90),
                            .init(color: .clear, location: 1.0),
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
                if shelf == "All" || shelf == "Wardrobe" || shelf == "Worn" {
                    wardrobe
                    MolibooServerWardrobeCatalogueView(client: client, accountID: accountID, embeddedQuery: $searchText)
                }
                if shelf == "All" || shelf == "Scrolls" {
                    emptyShelf("Scrolls", symbol: "scroll",
                               "No scrolls yet.")
                }
                if shelf == "All" || shelf == "Enhancements" {
                    emptyShelf("Enhancements", symbol: "sparkles",
                               "No enhancements yet.")
                }
                if shelf == "All" || shelf == "Scenes" { scenes }
                if shelf == "All" || shelf == "Certificates" {
                    Text("Certificates").font(.headline).accessibilityAddTraits(.isHeader)
                    MolibooGenesisCertificateEntry(characterID: resident.registryID)
                }
            }
            .padding(ModulaSpacing.lg)
            .frame(maxWidth: 860)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle("Inventory").navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .navigationBar)
        .accessibilityIdentifier("world.inventory")
        .task(id: bagAttempt) {
            loadFailed = false
            do {
                let api = try await MolibooGameAPI.forAccount(accountID, client: client)
                let inventory = try await api.inventory()
                guard !Task.isCancelled else { return }
                owned = inventory.entries.filter { $0.status == "owned" }
            } catch {
                if !Task.isCancelled { loadFailed = true }
            }
        }
    }

    private var hero: some View {
        let totalCount = (owned?.count ?? 0) + offered.count
        return HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(Color(uiColor: .secondarySystemGroupedBackground))
                if let dna = resident.dna {
                    MolibooGenesisDNAFigure(dna: dna, size: 50, outfit: outfit)
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 60, height: 60)
                        .offset(y: 2)
                }
            }
            .frame(width: 62, height: 62)
            .clipShape(Circle())
            .overlay(Circle().strokeBorder(Color.primary.opacity(0.08), lineWidth: 1))

            VStack(alignment: .leading, spacing: 3) {
                Text("\(resident.displayName)'s bag")
                    .font(.system(.title3, design: .rounded).weight(.bold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text("\(totalCount) items · \(worn.isEmpty ? "Natural" : "\(worn.count) worn")")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Button {
                HapticEngine.shared.play(.selection)
                withAnimation(.spring(response: 0.30, dampingFraction: 0.82)) {
                    showSearch.toggle()
                    if !showSearch { searchText = "" }
                }
            } label: {
                Image(systemName: showSearch ? "xmark" : "magnifyingglass")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .frame(width: 38, height: 38)
                    .modulaGlass(in: Circle(), interactive: true, specular: true)
            }
            .buttonStyle(ModulaPressStyle(scale: 0.94, haptic: nil))
            .accessibilityLabel(showSearch ? "Close search" : "Search bag")
        }
        .padding(.vertical, 4)
    }

    private func bagStatPill(_ label: String, ink: Color) -> some View {
        Text(label)
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(ink.opacity(0.86))
            .lineLimit(1)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color.white.opacity(0.62), in: Capsule())
    }

    @ViewBuilder private var wardrobe: some View {
        if loadFailed {
            Text("The server bag could not be loaded.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button("Try again") { bagAttempt += 1 }
                .accessibilityIdentifier("world.inventory.retry")
        } else if owned == nil {
            ProgressView("Checking the server bag…")
        } else if owned?.isEmpty == true {
            Text("No pieces owned on the server yet.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        } else if let owned, !owned.isEmpty {
            Text("Owned").font(.headline).accessibilityAddTraits(.isHeader)
            grid { ForEach(owned) { entry in
                cell(name: entry.item.name, note: "Owned",
                     piece: offered.first { $0.id == entry.item.itemId },
                     symbol: entry.item.slot.symbol, iconKey: entry.item.iconKey)
            } }
        }
        if !worn.isEmpty {
            Text("Worn now").font(.subheadline.weight(.semibold))
            // One dressed figure wearing the whole look, pieces named
            // beside it -- not the same Moliboo repeated per piece.
            HStack(spacing: ModulaSpacing.sm) {
                if let dna = resident.dna {
                    MolibooGenesisDNAFigure(dna: dna, size: 104, outfit: outfit)
                        .frame(width: 124, height: 124)
                }
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(worn) { item in
                        Label(item.name, systemImage: "checkmark.circle.fill")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.primary)
                    }
                    Text("Free · change the look in Studio")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(ModulaSpacing.sm)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.045),
                        in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("world.inventory.worn")
        }
    }

    private var scenes: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Scenes").font(.headline).accessibilityAddTraits(.isHeader)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: dynamicTypeSize.isAccessibilitySize ? 200 : 140), spacing: 12)],
                      alignment: .leading, spacing: 12) {
                ForEach(MolibooHomeScene.allCases) { choice in
                    VStack(alignment: .leading, spacing: 5) {
                        GeometryReader { geo in
                            Image(choice.assetName).resizable().interpolation(.high).scaledToFill()
                                .frame(width: geo.size.width, height: geo.size.height).clipped()
                        }
                        .frame(height: 68).clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .stroke(scene == choice ? Color.accentColor : .clear, lineWidth: 2.4))
                        Text(choice.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                        Text(scene == choice ? "Current home" : "In Studio").font(.caption).foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    private func grid<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: dynamicTypeSize.isAccessibilitySize ? 220 : 132), spacing: 10)],
                  alignment: .leading, spacing: 10) { content() }
    }

    /// The actual piece on this being wherever the fitted art exists;
    /// a plain symbol only for a server row this build has no art for,
    /// never another piece's picture.
    private func cell(name: String, note: String, piece: MolibooWardrobePiece?,
                      symbol: String, iconKey: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            ZStack {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(LinearGradient(
                        colors: [Color(red: 0.88, green: 0.92, blue: 0.99),
                                 Color(red: 0.97, green: 0.90, blue: 0.84)],
                        startPoint: .top, endPoint: .bottom))
                if let piece, let dna = resident.dna {
                    MolibooGenesisDNAFigure(dna: dna, size: 76,
                                            outfit: ResidentOutfit(items: [piece.slot: piece.id]))
                } else if let iconKey, UIImage(named: iconKey) != nil {
                    // The piece's own bundled art, by the server's exact
                    // icon key -- never a generic symbol when it exists.
                    Image(iconKey).resizable().scaledToFit().padding(6)
                        .accessibilityHidden(true)
                } else {
                    Image(systemName: symbol).font(.title2)
                        .foregroundStyle(Color(red: 0.10, green: 0.16, blue: 0.28))
                }
            }
            .frame(height: 92)
            Text(name).font(.caption.weight(.semibold))
                .lineLimit(2, reservesSpace: true)
            Text(note).font(.caption2).foregroundStyle(.secondary)
                .lineLimit(2, reservesSpace: true)
        }
        .padding(8).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private func emptyShelf(_ title: String, symbol: String, _ line: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.headline).accessibilityAddTraits(.isHeader)
            HStack(spacing: 12) {
                Image(systemName: symbol).font(.title3).foregroundStyle(.secondary)
                    .frame(width: 56, height: 56)
                    .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .accessibilityHidden(true)
                Text(line).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(minHeight: 56)
        }
    }
}

// MARK: - Server wardrobe catalogue (server #477, read-only)
//
// The pieces that really exist on the server: free, earnable through
// one named quest, or already owned by this account. No prices, no
// rarity, no checkout and no equip button — wearing a server piece
// on the Genesis resident has no canonical server path yet, and the
// shelf says that instead of dressing anyone locally and calling it
// owned. Until the route is deployed it answers routeNotFound and
// this says "not on the live server yet", never an empty catalogue.

/// Search, filters and sort over the server wardrobe, pure so they
/// are testable and can never surface a row the contract refused
/// (callers hand in sanitised items only).
enum MolibooServerWardrobeBrowse {
    enum Sort: String, CaseIterable, Identifiable {
        case catalogue, name, kind
        var id: String { rawValue }
        var title: String {
            switch self {
            case .catalogue: "Catalogue"
            case .name: "Name"
            case .kind: "Kind"
            }
        }
    }

    /// The slots actually present, in wearable order.
    static func slots(_ items: [MolibooWardrobeCatalogueItem]) -> [MolibooWearableSlot] {
        MolibooWearableSlot.allCases.filter { slot in items.contains { $0.wearableSlot == slot } }
    }

    static func shown(_ items: [MolibooWardrobeCatalogueItem], query: String,
                      state: String, slot: MolibooWearableSlot?,
                      sort: Sort) -> [MolibooWardrobeCatalogueItem] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let hits = items.filter { item in
            (state == "All" || item.stateLabel == state)
                && (slot == nil || item.wearableSlot == slot)
                && (q.isEmpty || item.name.localizedCaseInsensitiveContains(q)
                    || (item.wearableSlot?.title.localizedCaseInsensitiveContains(q) ?? false)
                    || (item.family?.localizedCaseInsensitiveContains(q) ?? false))
        }
        switch sort {
        case .catalogue:
            return hits
        case .name:
            return hits.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        case .kind:
            return hits.sorted {
                let a = MolibooWearableSlot.allCases.firstIndex(of: $0.wearableSlot ?? .aura) ?? 0
                let b = MolibooWearableSlot.allCases.firstIndex(of: $1.wearableSlot ?? .aura) ?? 0
                return a == b
                    ? $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
                    : a < b
            }
        }
    }
}

struct MolibooServerWardrobeCatalogueView: View {
    let client: GreenfieldClient
    let accountID: String?
    /// Set when embedded in the bag: the bag header's expandable search
    /// drives the query, and the catalogue's own search field and slot
    /// rail are not drawn (one search, one filter strip).
    var embeddedQuery: Binding<String>? = nil
    @State private var items: [MolibooWardrobeCatalogueItem]?
    @State private var questTitles: [String: String] = [:]
    @State private var catalogueAttempt = 0
    @State private var notDeployed = false
    @State private var loadFailed = false
    @State private var filter = "All"
    @State private var slot: MolibooWearableSlot?
    @State private var query = ""
    @State private var sort: MolibooServerWardrobeBrowse.Sort = .catalogue
    @State private var preview: MolibooWardrobeCatalogueItem?
    private let filters = ["All", "Free", "Earnable", "Owned"]

    private var effectiveQuery: String { embeddedQuery?.wrappedValue ?? query }

    private var shown: [MolibooWardrobeCatalogueItem] {
        MolibooServerWardrobeBrowse.shown(items ?? [], query: effectiveQuery, state: filter,
                                          slot: slot, sort: sort)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if notDeployed || loadFailed {
                Text(notDeployed ? "Server wardrobe is unavailable on this server." : "The server wardrobe could not be loaded.")
                    .font(.caption).foregroundStyle(.secondary)
                Button("Try again") { catalogueAttempt += 1 }
                    .font(.footnote.weight(.semibold)).frame(minHeight: 44)
                    .accessibilityIdentifier("world.inventory.catalogue.retry")
            } else if let items {
                if items.isEmpty {
                    Text("No pieces yet.").font(.caption).foregroundStyle(.secondary)
                } else {
                    if embeddedQuery == nil {
                    HStack(spacing: 8) {
                        searchField
                        Menu {
                            Section("Filter") {
                                ForEach(filters, id: \.self) { name in
                                    Button {
                                        filter = name
                                    } label: {
                                        Label(name, systemImage: filter == name ? "checkmark" : "line.3.horizontal.decrease")
                                    }
                                }
                            }
                            Section("Sort") {
                                ForEach(MolibooServerWardrobeBrowse.Sort.allCases) { choice in
                                    Button {
                                        sort = choice
                                    } label: {
                                        Label(choice.title, systemImage: sort == choice ? "checkmark" : "arrow.up.arrow.down")
                                    }
                                }
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "line.3.horizontal.decrease.circle")
                                if filter != "All" {
                                    Text(filter).font(.caption.weight(.bold))
                                }
                            }
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(filter == "All" ? .primary : Color.accentColor)
                            .padding(.horizontal, 12)
                            .frame(minHeight: 40)
                            .background(Color.primary.opacity(0.06), in: Capsule())
                        }
                        .accessibilityLabel("Filter and sort catalogue")
                        .accessibilityIdentifier("world.inventory.catalogue.sort")
                    }
                    }
                    if embeddedQuery == nil {
                    rail {
                        chip("Everything", selected: slot == nil) { slot = nil }
                        ForEach(MolibooServerWardrobeBrowse.slots(items)) { choice in
                            chip(choice.title, selected: slot == choice) { slot = choice }
                                .accessibilityIdentifier("world.inventory.catalogue.slot.\(choice.rawValue)")
                        }
                    }
                    .mask(
                        LinearGradient(
                            stops: [
                                .init(color: .black, location: 0.0),
                                .init(color: .black, location: 0.90),
                                .init(color: .clear, location: 1.0),
                            ],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    }
                    HStack {
                        Text("\(shown.count) of \(items.count) pieces")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text("Catalogue")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color.primary.opacity(0.06), in: Capsule())
                    }
                    if shown.isEmpty {
                        Text(effectiveQuery.isEmpty ? "Nothing matches your filter." : "Nothing matches your search.").font(.caption).foregroundStyle(.secondary)
                            .frame(minHeight: 44, alignment: .topLeading)
                    } else {
                        LazyVGrid(
                            columns: [
                                GridItem(.flexible(), spacing: 10),
                                GridItem(.flexible(), spacing: 10),
                                GridItem(.flexible(), spacing: 10)
                            ],
                            alignment: .leading,
                            spacing: 10
                        ) {
                            ForEach(shown) { item in cell(item) }
                        }
                    }
                }
            } else {
                ProgressView()
            }
        }
        .accessibilityIdentifier("world.inventory.catalogue")
        .task(id: catalogueAttempt) { if items == nil { await load() } }
        .sheet(item: $preview) { item in
            ModulaSheet(sizing: .content()) { detail(item) }
                .modulaSheetStyle()
        }
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Search pieces", text: $query)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .accessibilityIdentifier("world.inventory.catalogue.search")
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                        .frame(width: 32, height: 32).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 12).frame(minHeight: 44)
        .background(Color.primary.opacity(0.06), in: Capsule())
    }

    private func rail<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) { content() }
        }
        .modulaHorizontalRail()
    }

    private func chip(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button {
            HapticEngine.shared.play(.selection)
            withAnimation(.spring(response: 0.25, dampingFraction: 0.80)) { action() }
        } label: {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(selected ? Color(uiColor: .systemBackground) : .primary)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(
                    selected
                        ? AnyShapeStyle(Color.accentColor)
                        : AnyShapeStyle(Color(uiColor: .secondarySystemGroupedBackground)),
                    in: Capsule()
                )
                .overlay(
                    Capsule().strokeBorder(
                        selected ? Color.white.opacity(0.22) : Color.primary.opacity(0.08),
                        lineWidth: 0.85
                    )
                )
        }
        .buttonStyle(ModulaPressStyle(scale: 0.94, haptic: nil))
        .frame(minHeight: 44)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }

    private func load() async {
        loadFailed = false
        notDeployed = false
        questTitles = [:]
        do {
            let api = try await MolibooGameAPI.forAccount(accountID, client: client)
            let catalogue = try await api.wardrobeCatalogue()
            guard !Task.isCancelled else { return }
            items = catalogue
            // Quest names are a courtesy read: a failure leaves the
            // honest generic line, never a guessed quest.
            if let quests = try? await api.quests(), !Task.isCancelled {
                questTitles = Dictionary(quests.map { ($0.questId, $0.title) },
                                         uniquingKeysWith: { first, _ in first })
            }
        } catch APIError.routeNotFound {
            if !Task.isCancelled { notDeployed = true }
        } catch {
            if !Task.isCancelled { loadFailed = true }
        }
    }

    /// The piece's own art. Every live row's exact icon key ships in
    /// MolibooItems.xcassets (63 of 63, verified 2026-12-13); the
    /// slot symbol is only for a future row this build has no art
    /// for, coloured by the piece's own palette, never a black glyph
    /// standing in for everything. No row is dressed onto the
    /// resident: none of the 63 maps to a fitted sprite or rig piece
    /// by exact id or name, so wearing one would be a neighbour's art
    /// under this piece's name.
    @ViewBuilder private func art(_ item: MolibooWardrobeCatalogueItem) -> some View {
        if UIImage(named: item.iconKey) != nil {
            Image(item.iconKey).resizable().scaledToFit()
        } else {
            Image(systemName: item.wearableSlot?.symbol ?? "tshirt.fill")
                .font(.title)
                .foregroundStyle(item.palette.first.map { Color(genesisHex: $0) } ?? .secondary)
        }
    }

    private func badge(_ item: MolibooWardrobeCatalogueItem) -> some View {
        let colour: Color = switch item.state {
        case "owned": .blue
        case "earnable": .orange
        default: .green
        }
        return Label(item.stateLabel,
                     systemImage: item.state == "owned" ? "checkmark.circle.fill"
                        : item.state == "earnable" ? "target" : "gift.fill")
            .font(.caption2.weight(.bold)).lineLimit(1).fixedSize()
            .foregroundStyle(colour)
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(colour.opacity(0.14), in: Capsule())
    }

    private func cell(_ item: MolibooWardrobeCatalogueItem) -> some View {
        let tint = item.palette.first.map { Color(genesisHex: $0) } ?? .gray
        return Button {
            HapticEngine.shared.play(.selection)
            preview = item
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                art(item)
                    .frame(maxWidth: .infinity).frame(height: 76)
                    .padding(6)
                    .background(LinearGradient(
                        colors: [tint.opacity(0.22), tint.opacity(0.06)],
                        startPoint: .topLeading, endPoint: .bottomTrailing),
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .accessibilityHidden(true)
                Text(item.name)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.leading)
                    .lineLimit(2, reservesSpace: true)
                badge(item)
            }
            .padding(8)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color(uiColor: .secondarySystemGroupedBackground),
                        in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(tint.opacity(0.20), lineWidth: 0.85)
            )
            .shadow(color: .black.opacity(0.05), radius: 5, y: 2)
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(ModulaPressStyle(scale: 0.95, haptic: nil))
        .accessibilityLabel("\(item.name), \(item.stateLabel)")
        .accessibilityHint("Shows the piece")
        .accessibilityIdentifier("world.inventory.catalogue.\(item.itemId)")
    }

    private func detail(_ item: MolibooWardrobeCatalogueItem) -> some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
            art(item)
                .frame(maxWidth: .infinity).frame(height: 190)
                .padding(10)
                .background(LinearGradient(
                    colors: [(item.palette.first.map { Color(genesisHex: $0) } ?? .gray).opacity(0.20),
                             Color.primary.opacity(0.04)],
                    startPoint: .top, endPoint: .bottom),
                    in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                .accessibilityHidden(true)
            Text(item.name)
                .font(.system(.title3, design: .rounded).weight(.bold))
            HStack(alignment: .center, spacing: 8) {
                badge(item)
                if let title = item.wearableSlot?.title {
                    Text(title)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                if let family = item.family, !family.isEmpty {
                    Text("· \(family.capitalized)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
            }
            if item.state == "earnable" {
                Label(
                    item.unlockQuestId.flatMap { questTitles[$0] }.map { "Earn through: \($0)" }
                        ?? "Earned through its own quest.",
                    systemImage: "sparkles"
                )
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.primary.opacity(0.85))
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(ModulaSpacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityIdentifier("world.inventory.catalogue.detail")
    }
}

// MARK: - Your goals, from the goals domain
//
// The home card used to be static copy about goals. It now reads the
// shipped goals domain (the same list the greeting and celebrations
// read): how many goals are active and the one that needs attention
// first, with the server's own progress percent, deadline and streak
// copied, never recomputed. A failed read is a failed read, an empty
// list is an invitation, and neither invents a goal.

enum MolibooGoalsSummary {
    /// The goal to show: earliest deadline first (overdue before
    /// upcoming), then the furthest along, then title and id so the
    /// choice is deterministic.
    static func focus(_ goals: [GoalDto]) -> GoalDto? {
        goals.filter { $0.status == .active }.sorted { a, b in
            switch (a.deadline, b.deadline) {
            case let (x?, y?) where x != y: return x < y
            case (_?, nil): return true
            case (nil, _?): return false
            default: break
            }
            if a.progressPercent != b.progressPercent { return a.progressPercent > b.progressPercent }
            return a.title == b.title ? a.id < b.id : a.title < b.title
        }.first
    }

    /// The card's load state: the last page that really loaded, and
    /// whether the latest load succeeded. The two are kept apart on
    /// purpose. Display may keep the last page through a reload, as
    /// it always has; the record action may not. If recording from
    /// Home completed the focus goal and the reload on dismiss then
    /// fails, the stale page still shows that goal as active with
    /// its old percent, so offering Record progress on it would be
    /// recording on a goal the server no longer has active. The
    /// action therefore needs the latest load to have succeeded,
    /// not merely a page to be present.
    struct LoadState: Equatable {
        /// The last page that really loaded; kept for display
        /// through a reload and after a failed one.
        private(set) var page: GoalPage? = nil
        /// Nil until a load finishes, and again while one is in
        /// flight; then whether that latest load succeeded.
        private(set) var lastLoadSucceeded: Bool? = nil

        init() {}

        /// A failed read with nothing to show. A failed reload keeps
        /// the last page on screen instead, as before.
        var showsFailure: Bool { page == nil && lastLoadSucceeded == false }

        /// The one goal Home may offer to record progress on: the
        /// focus goal already shown, and only when the latest load
        /// succeeded. Loading, a failed first read, a reload still
        /// in flight or failed, an empty list and a list with
        /// nothing active all offer no record action -- there is no
        /// goal known to be active to record on, and none is
        /// invented.
        var recordTarget: GoalDto? {
            guard lastLoadSucceeded == true, let page else { return nil }
            return MolibooGoalsSummary.focus(page.items)
        }

        /// A load is starting, so the page on screen is no longer
        /// known to be current: keep showing it, stop offering to
        /// record on it until this load succeeds.
        mutating func started() { lastLoadSucceeded = nil }

        mutating func succeeded(with page: GoalPage) {
            self.page = page
            lastLoadSucceeded = true
        }

        /// Keep the last page for display; it is stale, so it must
        /// not carry a record action.
        mutating func failed() { lastLoadSucceeded = false }
    }

    static func countLine(active: Int, hasMore: Bool) -> String {
        "\(active)\(hasMore ? "+" : "") active goal\(active == 1 && !hasMore ? "" : "s")"
    }
}

struct MolibooGoalsSummaryCard: View {
    let client: GreenfieldClient
    /// The Home visit's one goals store, owned by World and shared
    /// with the Goals sheet -- never a second store for this card, so
    /// a record intent whose answer was lost keeps its idempotency
    /// key whether the person retries here or in the sheet. Nil
    /// until World has an account to scope it to; no store, no
    /// record action.
    var store: GoalsStore?
    /// The account the loaded page must belong to. A change drops
    /// the page before anything reloads, so one account's goals are
    /// never shown -- or recorded on -- under another.
    var accountID: String?
    /// True while the goals sheet is open; the card reloads when it
    /// closes, so progress recorded there is what home shows.
    var goalsSheetOpen: Bool = false
    let action: () -> Void
    @State private var load = MolibooGoalsSummary.LoadState()
    @State private var loadedAccountID: String?
    @State private var recordGoal: GoalDto?
    /// Bumped when the record sheet closes, so the card reloads the
    /// server's percent exactly as it does when the Goals sheet does.
    @State private var reloadCount = 0

    private var loadID: String { "\(accountID ?? "")|\(goalsSheetOpen)|\(reloadCount)" }

    var body: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
            Button(action: action) {
                HStack(spacing: ModulaSpacing.sm) {
                    Image(systemName: "target").accessibilityHidden(true)
                    content
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
                // The 44pt target lives inside the button: in the
                // loading and failed states the caption alone is
                // well under it, and the card padding and glass
                // around this button are not interactive.
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("world.goals.card")
            .accessibilityHint("Opens your goals")
            // Record alone, by the council's decision: the existing
            // record sheet for the focus goal shown above -- same
            // store call, same per-intent idempotency, the person's
            // own amount and unit, never a guessed increment. No
            // Home reaction is added here, and a completion stays
            // the S6 detector's moment, never celebrated twice.
            if let store,
               let goal = load.recordTarget {
                Button {
                    store.beginProgressIntent()
                    recordGoal = goal
                } label: {
                    Label("Record progress", systemImage: "plus.circle")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 14)
                        .frame(minHeight: 44)
                        .modulaGlass(in: Capsule(), interactive: true)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("world.goals.recordProgress")
                .accessibilityHint("Records progress on \(goal.title)")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(ModulaSpacing.sm)
        .modulaGlass(in: RoundedRectangle(cornerRadius: ModulaRadius.medium, style: .continuous), interactive: false)
        .foregroundStyle(.primary)
        .task(id: loadID) {
            if loadedAccountID != accountID {
                loadedAccountID = accountID
                load = MolibooGoalsSummary.LoadState()
                recordGoal = nil
            }
            guard !goalsSheetOpen, accountID != nil else { return }
            load.started()
            do {
                let fetched = try await client.listGoals(filter: .active, limit: 50)
                guard !Task.isCancelled else { return }
                load.succeeded(with: fetched)
            } catch {
                // Any failure, not only the first read: the last
                // page stays on screen, but a stale page must not
                // offer Record progress (see LoadState).
                if !Task.isCancelled { load.failed() }
            }
        }
        .sheet(item: $recordGoal, onDismiss: { reloadCount += 1 }) { goal in
            Group {
                ModulaSheet(sizing: .form) {
                    if let store {
                        RecordProgressView(store: store, goal: goal) { recordGoal = nil }
                    }
                }
            }
            .modulaSheetStyle()
        }
    }

    @ViewBuilder private var content: some View {
        if let page = load.page, let goal = MolibooGoalsSummary.focus(page.items) {
            VStack(alignment: .leading, spacing: 4) {
                Text(MolibooGoalsSummary.countLine(active: page.items.count, hasMore: page.hasMore))
                    .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Text(goal.title).font(.subheadline.weight(.semibold))
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                ProgressView(value: Double(min(max(goal.progressPercent, 0), 100)), total: 100)
                Text(detail(goal)).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else if load.page != nil {
            Text("No active goals yet. Set one together — progress, streaks and deadlines will be real.")
                .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
        } else if load.showsFailure {
            Text("Your goals could not be loaded. Tap to open Goals.")
                .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.leading)
        } else {
            HStack(spacing: 8) {
                ProgressView()
                Text("Loading your goals…").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func detail(_ goal: GoalDto) -> String {
        var parts = ["\(goal.progressPercent)%"]
        if let deadline = goal.deadline {
            parts.append(deadline < Date()
                         ? "deadline was \(deadline.formatted(date: .abbreviated, time: .omitted))"
                         : "by \(deadline.formatted(date: .abbreviated, time: .omitted))")
        }
        if goal.streakCurrentDays > 0 {
            parts.append("\(goal.streakCurrentDays)-day streak")
        }
        return parts.joined(separator: " · ")
    }
}
