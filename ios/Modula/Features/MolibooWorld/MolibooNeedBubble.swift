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
            HStack(spacing: 7) {
                Image(systemName: need.symbol)
                VStack(alignment: .leading, spacing: 0) {
                    Text(need.title).font(.caption.weight(.semibold))
                    Text(need.actionTitle).font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                }
            }
            .foregroundStyle(.primary)
            .fixedSize()
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
                .modulaGlass(in: Capsule(), interactive: true)
                .overlay(alignment: .bottomLeading) {
                    // Thought-bubble tail towards the pet.
                    Circle().fill(.regularMaterial).frame(width: 8, height: 8).offset(x: 6, y: 9)
                }
        }
        .buttonStyle(ModulaPressStyle(scale: 0.92, haptic: nil))
        .scaleEffect(popped || reduceMotion ? 1 : 0.6, anchor: .bottomLeading)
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
