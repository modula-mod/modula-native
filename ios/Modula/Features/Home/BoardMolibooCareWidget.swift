import SwiftUI

/// Moliboo Care widget — the equipped Moliboo's face + name, today's streak
/// and the next achievement's progress bar. Device coins are retired.
///
/// Data (all on-device, no new permissions/backend):
/// - Resident: the Genesis Personal from `MolibooResidentCenter` only;
///   unresolved shows honest copy and no stats (A0).
/// - Streak / achievements: `MascotProgressStore.shared`
///   (UserDefaults-backed, "composer.mascot.progress").
///
/// Sizes: Small + Medium. Tap opens the Moliboo settings (handled in
/// `BoardView.tapped`, case `.molibooCare`).
/// Empty state: no Moliboo equipped -> face placeholder + "Choose your Moliboo".
struct BoardMolibooCareFace: View {
    let size: BoardWidgetSize

    @Environment(AppEnvironment.self) private var app
    /// The Genesis resident only — never a kind key or a preview.
    private var residentState: MolibooResidentState { MolibooResidentCenter.shared.state }

    private var progress: MascotProgressStore { MascotProgressStore.shared }

    /// The Moliboo's current posture (Presence S3): the home default —
    /// the last mode the user used, or Companion. Read-only here (§2.3).
    private var boardMode: MolibooMode { MolibooModeStore().homeDefault }

    /// First achievement not yet unlocked (nil when all are unlocked).
    private var nextAchievement: MascotAchievement? {
        MascotAchievement.all.first { !progress.isUnlocked($0) }
    }

    var body: some View {
        Group { face }
        .task { await MolibooResidentCenter.shared.load(client: app.client, accountID: app.auth.account?.accountId) }
    }
    @ViewBuilder private var face: some View {
        switch BoardFamily(size) {
        case .square, .round, .inline:
            // Small (square) / circle / pill: face + streak flame + count.
            smallFace
        default:
            // Medium (wide): face + name + streak + next-achievement progress.
            mediumFace
        }
    }

    // MARK: - Small

    private var smallFace: some View {
        VStack(spacing: ModulaSpacing.xxs) {
            molibooArt(size: 44)
            if residentState.isResident {
                HStack(spacing: ModulaSpacing.xxs) {
                    Image(systemName: "flame.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.orange)
                    Text("\(progress.streak)")
                        .font(.system(size: 20, weight: .bold, design: .rounded))
                        .monospacedDigit()
                }
                .accessibilityLabel("\(progress.streak) day streak")
            } else {
                Text(residentState.unresolvedTitle ?? "")
                    .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center).lineLimit(3)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(ModulaSpacing.xs)
    }

    // MARK: - Medium

    private var mediumFace: some View {
        HStack(spacing: 14) {
            molibooArt(size: 56)
            VStack(alignment: .leading, spacing: ModulaSpacing.xxs) {
                Text(residentState.companion?.displayName ?? residentState.unresolvedTitle ?? "Your Moliboo")
                    .font(.system(size: 17, weight: .bold, design: .rounded))
                    .lineLimit(1)
                if residentState.isResident {
                    HStack(spacing: ModulaSpacing.xxs) {
                        Image(systemName: "flame.fill")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.orange)
                        Text(progress.streak == 1 ? "1 day" : "\(progress.streak) days")
                            .font(.system(size: 14, weight: .semibold))
                    }
                    .accessibilityLabel("\(progress.streak) day streak")
                    HStack(spacing: ModulaSpacing.xxs) {
                        Image(systemName: boardMode.symbol)
                            .font(.system(size: 11, weight: .semibold))
                        Text(boardMode.title)
                            .font(.system(size: 12, weight: .medium))
                    }
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("Mode: \(boardMode.title)")
                    Spacer(minLength: 0)
                    nextAchievementRow
                } else {
                    // A0 fix 2: unresolved shows no streak, mode or
                    // achievement — legacy numbers under "No Moliboo born
                    // yet" would claim a resident that is not resolved.
                    Text(residentState.unresolvedMessage ?? "")
                        .font(.caption).foregroundStyle(.secondary).lineLimit(4)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(BoardMetrics.padding)
    }

    /// Next achievement progress bar, or the daily chest state when all are done.
    private var nextAchievementRow: some View {
        Group {
            if let next = nextAchievement {
                let p = progress.progress(for: next)
                VStack(alignment: .leading, spacing: ModulaSpacing.xxs) {
                    HStack(spacing: ModulaSpacing.xxs) {
                        Image(systemName: next.symbol)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.secondary)
                        Text(next.title)
                            .font(.system(size: 13, weight: .semibold))
                            .lineLimit(1)
                        Spacer(minLength: 0)
                        Text("\(p.value)/\(p.goal)")
                            .font(.system(size: 12, weight: .semibold, design: .rounded))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    ProgressView(value: Double(p.value), total: Double(max(p.goal, 1)))
                        .progressViewStyle(.linear)
                        .tint(.orange)
                }
                .accessibilityLabel("\(next.title), \(p.value) of \(p.goal)")
            } else {
                Label("All achievements unlocked", systemImage: "checkmark.seal.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - Art

    @Environment(\.accessibilityReduceMotion) private var boardReduceMotion
    @Environment(\.scenePhase) private var boardScenePhase
    @State private var boardBlinking = false
    @State private var boardOnScreen = true
    @State private var boardLowPower = ProcessInfo.processInfo.isLowPowerModeEnabled

    /// The equipped Moliboo's figure (still pose), or a placeholder
    /// when none is equipped.
    ///
    /// Presence S1 (§1.1/§1.4): the Board is the doorstep, not the home — its
    /// motion ceiling is `MolibooPresenceMotionPolicy.boardMode`, a static
    /// render with at most the blink. Council session 2 made that blink
    /// real. The old code used a periodic 4.5 s timeline and then tested
    /// the phase modulo 4.5 s: periodic dates differ by exactly the
    /// period, so the phase never moved, and depending on when the tile
    /// appeared the figure either never blinked or stayed whole-body
    /// squashed to 0.94 while active. A body squash is not an eye blink
    /// in either case.
    ///
    /// Now one sparse task sleeps to the being's own next blink window
    /// (`MolibooResidentIdlePolicy.nextBlink`, derived from the absolute
    /// phase, so it starts and ends whatever the appearance time), closes
    /// only the eyes for 0.14 s, and sleeps again: no timeline, no frame
    /// loop, no breath, travel, wave or ambient cycle on the doorstep.
    /// A body that cannot really blink — plain DNA, or a rig with no
    /// blink bones — stays still, never squashed and never substituted.
    /// Fences: Reduce Motion (system or Modula's own; the old code read
    /// the system value alone), Low Power, an inactive scene and a tile
    /// scrolled away all hold the still pose. Care truth above (streak,
    /// next achievement) is read from the same stores as before —
    /// nothing is invented and nothing here pays stage prices.
    @ViewBuilder
    private func molibooArt(size: CGFloat) -> some View {
        // Day-mood wearing (§1.3): the still pose wears the day's mood,
        // resolved from the same stores Home uses (local care state,
        // streak, clock). This changes the POSE only — the S1 motion
        // ceiling below (static render, at most the blink) is unchanged.
        let dayMood = residentState.companion.map { MolibooDayMood.resolve(now: Date(), resident: $0, streak: progress.streak) }
        let dna = residentState.companion?.dna
        // The being's own blink interval, or nil for a body with no
        // sprite or rig to blink with. Resolved on body changes and blink
        // edges only; there is no per-frame work on the Board.
        let interval = dna.flatMap {
            AliveMolibooResidentFigure.resolve(dna: $0)?.personality.blinkInterval
        }
        let allowed = interval != nil && MolibooResidentIdlePolicy.allowsMotion(
            reduceMotion: ModulaEffectGate.reduceMotion(boardReduceMotion),
            lowPower: boardLowPower, sceneActive: boardScenePhase == .active,
            onScreen: boardOnScreen)
        Group {
            if let dna {
                MolibooGenesisDNAFigure(
                    dna: dna, size: size, smiling: dayMood?.emotion != .sleepy,
                    idle: allowed && boardBlinking ? .blinkOnly(closed: true) : .still)
            } else {
                Image(systemName: "pawprint.fill").font(.title).foregroundStyle(.secondary)
            }
        }
        .onScrollVisibilityChange(threshold: 0.05) { visible in
            if boardOnScreen != visible { boardOnScreen = visible }
        }
        .onReceive(NotificationCenter.default.publisher(
            for: Notification.Name.NSProcessInfoPowerStateDidChange)) { _ in
            boardLowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        }
        .task(id: "\(allowed)|\(interval ?? 0)") {
            boardBlinking = false
            guard allowed, let interval else { return }
            while !Task.isCancelled {
                guard let window = MolibooResidentIdlePolicy.nextBlink(
                    at: Date().timeIntervalSinceReferenceDate, interval: interval)
                else { return }
                do { try await Task.sleep(for: .seconds(window.delay)) }
                catch { return }
                if Task.isCancelled { return }
                boardBlinking = true
                do { try await Task.sleep(for: .seconds(window.duration)) }
                catch { boardBlinking = false; return }
                boardBlinking = false
            }
        }
    }
}
