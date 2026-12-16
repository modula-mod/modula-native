import SwiftUI
import Observation

// MARK: - Pull-to-refresh, owned by the island (2026-12-16)
//
// The pull itself is still SwiftUI's `.refreshable` underneath -- on
// secondary screens iOS still draws its own list spinner while the
// finger holds the pull, and replacing pull-to-refresh scroll behaviour
// app-wide during the freeze P0 would be reckless. What changed is the
// state the person reads: the refresh runs as an island session that
// emerges from the Dynamic Island area and melts back when the real
// work finishes. It ends neutrally. The stores swallow their own
// errors, so the old unconditional "Updated" announcement claimed a
// success nobody proved; a failure surfaces through the store's own
// held island error instead. No invented counts, no fake minimum delay.

/// Counts finished refreshes; a main-actor class so the @Sendable refresh closure can bump it safely.
@MainActor @Observable
final class ModulaRefreshPulse {
    var completed = 0
}

struct ModulaRefreshEffect: ViewModifier {
    // SwiftUI's own refreshable isolation, so rerouted callers keep
    // reading their view state exactly as before.
    let action: @MainActor @Sendable () async -> Void
    @State private var pulse = ModulaRefreshPulse()

    func body(content: Content) -> some View {
        let pulse = pulse
        let action = action
        content
            .refreshable {
                await ModulaToastCenter.shared.runRefresh { await action() }
                await MainActor.run {
                    HapticEngine.shared.play(.drop)
                    pulse.completed += 1
                }
            }
    }
}
