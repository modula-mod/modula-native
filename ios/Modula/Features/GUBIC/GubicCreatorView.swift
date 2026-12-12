import SwiftUI

/// Creator: the package requirements and the developer's real, read-only
/// submissions. Native Studio makes local module drafts only — it cannot
/// create a publisher, build a game or submit one, and this page says so
/// instead of sending people there to do the impossible.
struct GubicCreatorView: View {
    let store: GubicStore
    @Environment(AppEnvironment.self) private var app
    @State private var publishers: [String] = []
    @State private var submissions: [GubicSubmission] = []
    @State private var state: GubicLoadState = .idle

    var body: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.lg) {
            VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
                Text("Make a game").font(.title3.bold())
                Text("Games are packages reviewed before they reach Gubic. Submitting one from this app is not available yet; your existing submissions and their real status are below.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            checklist
            Text("Developer Studio in this app makes local module drafts; it does not build or submit games.")
                .font(.footnote).foregroundStyle(.secondary)
            monetisation
            Text("Your submissions").font(.title3.bold())
            submissionsList
        }
        .task { await load() }
    }

    private var checklist: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
            Text("What a game package must contain").font(.headline)
            ForEach(Self.rules, id: \.self) { rule in
                Label(rule, systemImage: "circle").font(.subheadline)
                    .foregroundStyle(.primary)
                    .symbolRenderingMode(.hierarchical)
            }
            Text("Retro emulation and MMORPG runtimes are planned for later and aren't accepted yet.")
                .font(.footnote).foregroundStyle(.secondary)
        }
        .padding(ModulaSpacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modulaGlass(in: RoundedRectangle(cornerRadius: ModulaRadius.large, style: .continuous), interactive: false)
    }

    static let rules = [
        "Engine: HTML5 canvas, Phaser or PlayCanvas, entry index.html",
        "Strict CSP: same-origin package files only (connect-src 'self' or 'none'), no remote scripts or WebSockets",
        "Bridge v1: lifecycle, plus score, achievements or lobby if used",
        "Up to 100 achievements, 1,000 points in total",
        "Multiplayer through GUBIC lobbies only, 2 to 16 players",
        "Age rating 4+, 9+, 12+ or 17+; package up to 64 MB",
    ]

    @ViewBuilder private var monetisation: some View {
        let allowed = store.capabilities.allows("gubic_creator_monetisation")
        VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
            Label(allowed ? "Your plan includes paid-game capability" : "Paid games and in-game purchases",
                  systemImage: allowed ? "checkmark.seal" : "lock").font(.headline)
            if !allowed {
                GubicPremiumNote(text: store.capabilities.loaded
                    ? "Paid games need Modula Horizon Plus, and no purchase path for games is live yet."
                    : "Plan details couldn't be loaded, so nothing about paid games is promised here.")
            }
        }
    }

    @ViewBuilder private var submissionsList: some View {
        if state == .loading {
            ModulaLoadingState(title: "Loading submissions…")
        } else if state != .loaded {
            GubicStateView(state: state, emptyTitle: "", emptyMessage: "", retry: { Task { await load() } })
        } else if publishers.isEmpty {
            GubicStateView(state: .loaded, emptyTitle: "No publisher yet",
                           emptyMessage: "No publisher is linked to this identity, and one cannot be created in the app yet.", symbol: "person.badge.plus")
        } else if submissions.isEmpty {
            GubicStateView(state: .loaded, emptyTitle: "No submissions yet",
                           emptyMessage: "Submissions you send for review show up here with their status.", symbol: "tray")
        } else {
            ForEach(submissions) { item in
                VStack(alignment: .leading, spacing: ModulaSpacing.hairline) {
                    HStack {
                        Text(item.title).font(.headline)
                        Spacer()
                        Text(item.status.capitalized).font(.caption.weight(.semibold))
                            .padding(.horizontal, ModulaSpacing.sm).padding(.vertical, ModulaSpacing.xxs)
                            .modulaGlass(in: Capsule(), interactive: false, tint: app.appearance.liveAccent.opacity(0.2))
                    }
                    Text([item.version.isEmpty ? nil : "Version \(item.version)", item.monetisation == "free" ? "Free" : nil].compactMap { $0 }.joined(separator: " · ")).font(.subheadline).foregroundStyle(.secondary)
                    if let reason = item.decisionReason { Text(reason).font(.footnote).foregroundStyle(.secondary) }
                }
                .padding(.vertical, ModulaSpacing.xs)
            }
        }
    }

    private func load() async {
        state = .loading
        do {
            publishers = try await store.publisherIDs()
            var all: [GubicSubmission] = []
            for publisher in publishers { all += try await store.submissions(publisher: publisher) }
            submissions = all
            state = .loaded
        } catch {
            state = .from(error)
        }
    }
}
