import SwiftUI

// Round 30: Moliboo World 2D need bubble. When your Moliboo is hungry, sleepy, messy or lonely, a small
// glass bubble floats by its head with the need; tap it to open Care. Hidden while asleep.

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

    var body: some View {
        Button {
            HapticEngine.shared.play(.selection)
            action()
        } label: {
            Label(need.title, systemImage: need.symbol)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.primary)
                .fixedSize()
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .modulaGlass(in: Capsule(), interactive: true)
                .overlay(alignment: .bottomLeading) {
                    // Thought-bubble tail towards the pet.
                    Circle().fill(.regularMaterial).frame(width: 8, height: 8).offset(x: 6, y: 9)
                }
        }
        .buttonStyle(ModulaPressStyle(scale: 0.92, haptic: nil))
        .symbolEffect(.pulse, isActive: animating && !reduceMotion)
        .accessibilityLabel("\(need.title). Opens care")
        .accessibilityIdentifier("world.need.\(need.rawValue)")
    }
}
