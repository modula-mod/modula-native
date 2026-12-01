import SwiftUI
import Observation

// MARK: - Round 8: pull-to-refresh effect
//
// Same refresh as before (system pull, drop haptic, "Updated" announcement), plus a small sparkle
// burst at the top edge when new content lands. Budgeted like every ambient effect: Off / Reduce
// Motion skip the sparkle, the haptic and announcement always play.

/// Counts finished refreshes; a main-actor class so the @Sendable refresh closure can bump it safely.
@MainActor @Observable
final class ModulaRefreshPulse {
    var completed = 0
}

struct ModulaRefreshEffect: ViewModifier {
    let action: @Sendable () async -> Void
    @State private var pulse = ModulaRefreshPulse()

    func body(content: Content) -> some View {
        let pulse = pulse
        let action = action
        content
            .refreshable {
                await action()
                await MainActor.run {
                    HapticEngine.shared.play(.drop)
                    UIAccessibility.post(notification: .announcement, argument: "Updated")
                    pulse.completed += 1
                }
            }
            .overlay(alignment: .top) {
                Color.clear
                    .frame(width: 140, height: 90)
                    .modulaBurst(trigger: pulse.completed, style: .sparkles, colors: ModulaBurstPalette.glow, haptic: false)
                    .allowsHitTesting(false)
            }
    }
}
