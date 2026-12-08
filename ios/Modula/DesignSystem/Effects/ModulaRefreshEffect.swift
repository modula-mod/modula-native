import SwiftUI
import Observation

// MARK: - Round 8: pull-to-refresh effect
//
// Same refresh as before (system pull, drop haptic, "Updated" announcement). The sparkle burst
// that used to fire at the top edge on completion is gone: pinned to the top of the whole view
// it landed on the header chrome (the "Inbox" folder pill in In-Mail) instead of the list.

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
    }
}
