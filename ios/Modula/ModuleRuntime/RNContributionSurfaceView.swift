import SwiftUI

/// Host placements for a downloaded RN contribution beyond the full
/// module route (`ModuleHost`): a tab body and a panel body, with the
/// host owning size, lifecycle and dismissal. A contribution may ask
/// (`surface.resizeRequest`, `surface.close`); this view decides.
///
/// Honest scope: this is the placement host, not a catalogue. Nothing
/// yet lists a downloadable tab or panel, because the registry has no
/// RN tab/panel product and the descriptor has no placement or
/// first-party provenance field, so no navigation surface mounts this
/// today. It exists so the lifecycle contract is real code with one
/// implementation when those fields land, not a second ModuleHost
/// chrome copied at the last minute.
struct RNContributionSurfaceView: View {
    let session: ModuleSession
    let runtime: ModuleRuntimeController
    var onClose: () -> Void = {}
    @State private var panelHeight: Double = 360

    var body: some View {
        Group {
            // canMountReactNative, not isValid alone: a watchdog
            // failure must unmount the surface (dismantle stops it)
            // instead of leaving the realm running in a tab or panel.
            // There is no retry here; the placement owner prepares a
            // fresh session, and the circuit breaker may refuse it.
            if session.canMountReactNative, session.runtimeKind == .downloadedReactNative {
                ReactNativeContainer(session: session, runtime: runtime)
                    .id(session.id)
                    .frame(height: session.placement == .panel ? panelHeight : nil)
                    .frame(maxWidth: .infinity, maxHeight: session.placement == .panel ? nil : .infinity)
            } else {
                ContentUnavailableView {
                    Label(session.manifest.name, systemImage: "square.stack.3d.up.slash")
                } description: {
                    Text(session.error ?? "This contribution can’t be opened right now.")
                }
            }
        }
        .accessibilityIdentifier("rn.contribution.\(session.placement.rawValue)")
        .onAppear {
            runtime.registerSurfaceHandlers(
                session,
                close: { onClose() },
                resize: { requested in
                    // Host decides: a tab never resizes, a panel is
                    // clamped to a usable band whatever JS asked for.
                    guard session.placement == .panel else { return nil }
                    let decided = min(max(requested, 180), 720)
                    panelHeight = decided
                    return decided
                })
            runtime.resume(session)
        }
        .onDisappear { runtime.suspend(session) }
    }
}
