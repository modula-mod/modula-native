import SwiftUI

// Moliboo World need bubble. When your Moliboo is hungry, sleepy,
// messy or lonely, a small glass bubble floats by its head naming
// the need AND the tap that answers it; tapping runs that real care
// action. Hidden while asleep.

enum MolibooNeed: String, CaseIterable, Sendable {
    case hungry, sleepy, messy, lonely

    var title: String {
        switch self {
        case .hungry: "Hungry"
        case .sleepy: "Sleepy"
        case .messy: "Needs a bath"
        case .lonely: "Wants a cuddle"
        }
    }

    /// The care this need asks for, in the words on the bubble.
    var actionTitle: String {
        switch self {
        case .hungry: "Tap to feed"
        case .sleepy: "Tap to nap"
        case .messy: "Tap to bathe"
        case .lonely: "Tap to cuddle"
        }
    }

    var careAction: MolibooCareAction {
        switch self {
        case .hungry: .feed
        case .sleepy: .nap
        case .messy: .bath
        case .lonely: .cuddle
        }
    }

    var symbol: String {
        switch self {
        case .hungry: "fork.knife"
        case .sleepy: "moon.zzz.fill"
        case .messy: "bubbles.and.sparkles.fill"
        case .lonely: "heart.fill"
        }
    }

    var accent: Color {
        switch self {
        case .hungry: Color(red: 0.96, green: 0.58, blue: 0.22)
        case .sleepy: Color(red: 0.48, green: 0.44, blue: 0.95)
        case .messy: Color(red: 0.20, green: 0.76, blue: 0.92)
        case .lonely: Color(red: 0.95, green: 0.36, blue: 0.56)
        }
    }

    /// The most pressing need, or nil when everything is fine (or it's asleep).
    static func top(hunger: Double, energy: Double, cleanliness: Double, mood: Double, asleep: Bool) -> MolibooNeed? {
        guard !asleep else { return nil }
        let scores: [(MolibooNeed, Double)] = [
            (.hungry, hunger - 65),
            (.sleepy, 30 - energy),
            (.messy, 35 - cleanliness),
            (.lonely, 35 - mood),
        ]
        guard let best = scores.max(by: { $0.1 < $1.1 }), best.1 > 0 else { return nil }
        return best.0
    }

    static func top(_ state: MolibooCareState) -> MolibooNeed? {
        top(hunger: state.hunger, energy: state.energy, cleanliness: state.cleanliness, mood: state.mood, asleep: state.asleep)
    }
}

struct MolibooNeedBubble: View {
    let need: MolibooNeed
    var animating: Bool
    var action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The pop (Slice 2): the bubble arrives — and re-arrives when
    /// the need changes — on the pop token, never a plain fade.
    @State private var popped = false

    var body: some View {
        Button {
            HapticEngine.shared.play(.selection)
            action()
        } label: {
            HStack(spacing: 9) {
                ZStack {
                    Circle()
                        .fill(
                            LinearGradient(
                                colors: [need.accent, need.accent.opacity(0.72)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 28, height: 28)
                        .shadow(color: need.accent.opacity(0.40), radius: 6, y: 2)
                    Image(systemName: need.symbol)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.white)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(need.title)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.primary)
                    Text(need.actionTitle)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(need.accent)
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.secondary)
                    .padding(.leading, 2)
            }
            .fixedSize()
            .padding(.leading, 6)
            .padding(.trailing, 12)
            .padding(.vertical, 6)
            .background(Color(uiColor: .systemBackground).opacity(0.86), in: Capsule())
            .modulaGlass(in: Capsule(), interactive: true, tint: need.accent.opacity(0.14), specular: true)
            .overlay(
                Capsule()
                    .strokeBorder(
                        LinearGradient(
                            colors: [need.accent.opacity(0.55), need.accent.opacity(0.18)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 1
                    )
            )
            .shadow(color: need.accent.opacity(0.22), radius: 12, y: 4)
        }
        .buttonStyle(ModulaPressStyle(scale: 0.94, haptic: nil))
        .scaleEffect(popped || reduceMotion ? 1 : 0.72, anchor: .top)
        .onAppear {
            withAnimation(MolibooMotionLanguage.resolve(.pop, reduceMotion: reduceMotion)) { popped = true }
        }
        .onChange(of: need) { _, _ in
            popped = false
            withAnimation(MolibooMotionLanguage.resolve(.pop, reduceMotion: reduceMotion)) { popped = true }
        }
        .symbolEffect(.pulse, isActive: animating && !ModulaEffectGate.reduceMotion(reduceMotion))
        .accessibilityLabel("\(need.title). \(need.actionTitle)")
        .accessibilityIdentifier("world.need.\(need.rawValue)")
    }
}
