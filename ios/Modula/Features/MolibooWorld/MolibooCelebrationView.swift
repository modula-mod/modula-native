import SwiftUI

// MARK: - Moliboo Presence S6 — the celebration surface (DESIGN §5)
//
// The §5 shape, in Presence v1 (the style resolves through the S1
// provider, `MolibooPresenceStyleStore`): full screen, the companion
// large on its own stage sky, ONE headline, the mandatory
// plain-language consequence sentence, ONE real card, and two honest
// exits — the ✕ is visible from the first frame, and the primary
// button below the card dismisses too. Both exits record the milestone
// (via the store) and never repeat it.
//
// Reduce Motion (§5.3's accessibility floor): the figure is still, no
// pulsing, no morphing — the celebration becomes a still card over the
// sky. Nothing here animates on a loop in any mode: free at rest.
//
// The figure is the SAME stage figure the World stage renders
// (`MolibooStageCharacter`) with the World's own character id — the
// companion itself, never a mascot swapped in for the occasion (§6).
struct MolibooCelebrationView: View {
    let milestone: MolibooMilestone
    /// The World's stage character id — the figure the user sees at home.
    let characterID: String
    /// The companion's DNA sky (S1), when the companion carries DNA.
    let sky: MolibooStageSky?
    /// The Genesis companion + its origin certificate: the anniversary
    /// milestone's real card is the certificate itself (§5.1).
    let genesis: MolibooGenesisCompanion?
    let certificate: MolibooGenesisCertificate?
    /// The server bonding state behind a bond milestone's card.
    let bonding: MolibooBondingState?
    /// Either exit: record (if not already) and dismiss. Never blocks.
    let onDismiss: () -> Void

    @State private var stage = MolibooStageState()
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion

    /// Presence v1, resolved through the S1 style provider — the
    /// celebration is part of the versioned Presence package (§5.3).
    private var style: MolibooPresenceStyle { MolibooPresenceStyleStore().currentStyle() }

    private var calm: Bool { ModulaEffectGate.reduceMotion(systemReduceMotion) }

    var body: some View {
        ZStack {
            skyBackground
            ScrollView {
                VStack(spacing: ModulaSpacing.lg) {
                    figure
                    Text(milestone.headline)
                        .font(.largeTitle.bold())
                        .multilineTextAlignment(.center)
                        .accessibilityIdentifier("celebration.headline")
                    Text(milestone.consequence)
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("celebration.consequence")
                    card
                    Button {
                        HapticEngine.shared.play(.confirmation)
                        onDismiss()
                    } label: {
                        Text("Back to \(companionName)'s world")
                            .font(.headline)
                            .frame(maxWidth: .infinity, minHeight: ModulaLayout.minimumTouch)
                    }
                    .buttonStyle(.modulaPrimary)
                    .accessibilityIdentifier("celebration.exit.primary")
                    Text(style.version.title)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                .padding(.horizontal, ModulaSpacing.lg)
                .padding(.top, 72)
                .padding(.bottom, ModulaSpacing.xl)
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
            }
        }
        .overlay(alignment: .topTrailing) {
            // Visible from the first frame (§5.2): a celebration is
            // skippable the moment it appears, never a trap.
            Button {
                onDismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.body.weight(.semibold))
                    .frame(width: 44, height: 44)
                    .background(.thinMaterial, in: Circle())
            }
            .padding(.top, ModulaSpacing.md)
            .padding(.trailing, ModulaSpacing.md)
            .accessibilityLabel("Close celebration")
            .accessibilityIdentifier("celebration.exit.close")
        }
        .accessibilityIdentifier("celebration.root")
        .onAppear { stage.wake(allowed: !calm) }
    }

    private var companionName: String {
        switch milestone {
        case .genesisAnniversary(_, _, _, _, let name): return name
        case .bondLevelUp(_, _, let name): return name
        case .firstDelegatedTask(_, let name): return name
        case .goalCompleted(_, _, _, _, _, _, let name): return name
        }
    }

    private var skyBackground: some View {
        Group {
            if let sky {
                LinearGradient(colors: sky.gradientColors, startPoint: .top, endPoint: .bottom)
                    .overlay { MolibooStageParticleField(sky: sky) }
            } else {
                Color(uiColor: .systemBackground)
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// The companion, large — the same stage figure as at home, with
    /// its ordinary idle life (breathing/blink via the stage state).
    /// Under Reduce Motion it does not animate at all: a still
    /// presence over a still card (§5.3). No celebration-only motion
    /// is added — no pulsing, no morphing, in any mode.
    private var figure: some View {
        MolibooStageCharacter(characterID: characterID,
                              emotion: .happy,
                              stage: stage,
                              animating: !calm,
                              gaze: 0)
            .frame(width: 248, height: 248)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(companionName)
            .accessibilityIdentifier("celebration.figure")
    }

    // MARK: - The one real card

    @ViewBuilder
    private var card: some View {
        switch milestone {
        case .genesisAnniversary:
            // The certificate IS the card (§5.1). The store only
            // presents this milestone when the certificate is in hand;
            // if it has gone missing since, the card is absent rather
            // than fabricated — the headline and consequence stand.
            if let genesis, let certificate {
                MolibooGenesisCertificateView(genesis: genesis, certificate: certificate)
                    .accessibilityIdentifier("celebration.card.certificate")
            }
        case .bondLevelUp(let level, let careDays, _):
            bondCard(level: level, careDays: careDays)
        case .firstDelegatedTask(let objective, _):
            taskCard(objective: objective)
        case .goalCompleted(_, let title, let current, let target, let unit, let completedAt, _):
            goalCard(title: title, current: current, target: target, unit: unit, completedAt: completedAt)
        }
    }

    /// Goal card: the real goal card's facts, rendered from the
    /// milestone's DTO-copied payload (modula-goals DESIGN §6.2) —
    /// the goal's title, its final current/target in its own unit,
    /// and its server-stamped completion date. Nothing else is shown,
    /// because nothing else was verified.
    private func goalCard(title: String, current: Double, target: Double, unit: String, completedAt: Date) -> some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
            HStack(spacing: ModulaSpacing.sm) {
                Image(systemName: "flag.checkered")
                    .foregroundStyle(.green)
                Text(title)
                    .font(.headline)
                Spacer()
                Text("Completed")
                    .font(.caption.weight(.bold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.green.opacity(0.16), in: Capsule())
            }
            Text("\(GoalAmountText.format(current)) of \(GoalAmountText.format(target)) \(unit)")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Text("Completed on \(MolibooMilestone.dayString(completedAt))")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .padding(ModulaSpacing.md)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .accessibilityIdentifier("celebration.card.goal")
    }

    /// Bond card: the level, and the server bonding facts behind it —
    /// care days from the milestone itself; streaks only when the
    /// visit's bonding state is in hand.
    private func bondCard(level: Int, careDays: Int) -> some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
            HStack(spacing: ModulaSpacing.sm) {
                Image(systemName: "heart.fill")
                    .foregroundStyle(.pink)
                Text("Bond level \(level) of 4")
                    .font(.headline)
                Spacer()
            }
            Text("\(careDays) \(careDays == 1 ? "day" : "days") of care recorded")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            if let bonding {
                Text("Current streak: \(bonding.currentStreak) \(bonding.currentStreak == 1 ? "day" : "days") · Longest: \(bonding.longestStreak) \(bonding.longestStreak == 1 ? "day" : "days")")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Text("Levels come from days of care — feeding, playing, grooming and chatting. There are four; this is earned, never bought.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding(ModulaSpacing.md)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .accessibilityIdentifier("celebration.card.bond")
    }

    /// Task card: the mission's own objective and its completed state —
    /// the record the detector verified, nothing embellished.
    private func taskCard(objective: String) -> some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
            HStack(spacing: ModulaSpacing.sm) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                Text("Delegated task")
                    .font(.headline)
                Spacer()
                Text("Completed")
                    .font(.caption.weight(.bold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.green.opacity(0.16), in: Capsule())
            }
            if !objective.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text(objective)
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text("Run as a governed mission through Modula's intelligence pipeline; its record shows the completed execution this celebration is based on.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding(ModulaSpacing.md)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .accessibilityIdentifier("celebration.card.task")
    }
}
