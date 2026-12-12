import SwiftUI

struct GubicGameDetailView: View {
    let gameId: String
    let initial: GubicGame?
    let store: GubicStore

    @Environment(AppEnvironment.self) private var app
    @State private var game: GubicGame?
    @State private var state: GubicLoadState = .idle
    @State private var achievements: [GubicAchievement] = []
    @State private var message: String?

    private var inLibrary: Bool { store.library.contains { $0.gameId == gameId } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: ModulaSpacing.lg) {
                if let game = game ?? initial {
                    hero(game)
                    actions(game)
                    if let message { Text(message).font(.footnote).foregroundStyle(.secondary) }
                    facts(game)
                    if !achievements.isEmpty { achievementSection }
                    NavigationLink { GubicLobbiesView(gameId: game.id, gameTitle: game.title, store: store) } label: {
                        HStack {
                            Label("Lobbies", systemImage: "person.3").font(.headline)
                            Spacer()
                            Image(systemName: "chevron.right")
                        }
                        .foregroundStyle(.primary)
                        .padding(ModulaSpacing.md)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .modulaGlass(in: RoundedRectangle(cornerRadius: ModulaRadius.large, style: .continuous), interactive: true)
                    .accessibilityIdentifier("gubic.detail.lobbies")
                } else if state == .loading || state == .idle {
                    ModulaLoadingState(title: "Loading game…")
                } else {
                    GubicStateView(state: state, emptyTitle: "Game not available", emptyMessage: "This game isn't published right now.",
                                   retry: { Task { await load() } })
                }
            }
            .padding(.horizontal, ModulaLayout.contentInset)
            .padding(.bottom, 140)
        }
        .navigationTitle(game?.title ?? initial?.title ?? "Game")
        .navigationBarTitleDisplayMode(.inline)
        .modulaCanvas()
        .task { await load() }
    }

    private func load() async {
        state = .loading
        do {
            game = try await store.game(gameId)
            state = game == nil ? .failed("Unexpected response") : .loaded
            achievements = (try? await store.achievements(for: gameId)) ?? []
        } catch {
            state = .from(error)
        }
    }

    private func hero(_ game: GubicGame) -> some View {
        HStack(alignment: .top, spacing: ModulaSpacing.md) {
            GubicGameArt(url: game.iconURL, size: 96)
            VStack(alignment: .leading, spacing: ModulaSpacing.xxs) {
                Text(game.title).font(.title2.bold())
                if !game.publisher.isEmpty {
                    if game.publisherVerified {
                        Label(game.publisher, systemImage: "checkmark.seal")
                            .font(.subheadline).foregroundStyle(.secondary)
                    } else {
                        Text(game.publisher).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                Text(game.summary).font(.subheadline).foregroundStyle(.secondary).lineLimit(4)
            }
        }
        .padding(.top, ModulaSpacing.sm)
    }

    @ViewBuilder private func actions(_ game: GubicGame) -> some View {
        VStack(spacing: ModulaSpacing.sm) {
            // One primary action, named for the real state. An installed,
            // runnable game plays; anything else goes to the one verified
            // install flow in the Hub; an unavailable game gets the plain
            // reason, never a dead button.
            if game.availability != "available" {
                Text(ProductHubCatalogue.gameUnavailableReason(game.availability))
                    .font(.subheadline).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else if app.catalogue.installations[game.id]?.isRunnable == true {
                ModulaButton(title: "Play", symbol: "play.fill") {
                    ModulaFeedback.play(.open)
                    app.navigation.open(.module(game.id, localPath: nil))
                }
                .accessibilityIdentifier("gubic.detail.play")
            } else {
                ModulaButton(title: app.catalogue.installedIDs.contains(game.id) ? "Manage in Product Hub" : "Install in Product Hub",
                             symbol: "arrow.down.circle") {
                    app.navigation.open(.productHub(.module(game.id, .overview)))
                }
                .accessibilityIdentifier("gubic.detail.get")
            }
            GubicAccentButton(title: inLibrary ? "Remove from Library" : "Add to Library", symbol: inLibrary ? "minus.circle" : "plus.circle") {
                Task {
                    do {
                        if inLibrary { try await store.removeFromLibrary(game.id) } else { try await store.addToLibrary(game.id) }
                        message = nil
                        ModulaFeedback.play(.complete, haptics: false)
                    } catch {
                        message = (error as? APIError)?.userFacingMessage ?? error.localizedDescription
                        ModulaFeedback.play(.error, haptics: false)
                    }
                }
            }
            .accessibilityIdentifier("gubic.detail.library")
        }
    }

    private func facts(_ game: GubicGame) -> some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
            if !game.genre.isEmpty { fact("Genre", game.genre) }
            if !game.categories.isEmpty { fact("Categories", game.categories.map { $0.capitalized }.joined(separator: ", ")) }
            if let runtime = GubicPresentation.runtimeTitle(game.runtime) { fact("Built with", runtime) }
            if !game.version.isEmpty { fact("Version", game.version) }
            if let age = game.ageRating, !age.isEmpty { fact("Age guidance", age) }
            if let bytes = game.downloadBytes, bytes > 0 { fact("Download", ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)) }
        }
        .padding(ModulaSpacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modulaGlass(in: RoundedRectangle(cornerRadius: ModulaRadius.large, style: .continuous), interactive: false)
    }

    private func fact(_ label: String, _ value: String) -> some View {
        HStack { Text(label).foregroundStyle(.secondary); Spacer(); Text(value.isEmpty ? "—" : value) }.font(.subheadline)
    }

    @ViewBuilder private var achievementSection: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
            Text("Achievements").font(.title3.bold())
            ForEach(achievements) { item in
                HStack(spacing: ModulaSpacing.sm) {
                    Image(systemName: item.unlockedAt == nil ? "trophy" : "trophy.fill")
                        .foregroundStyle(item.unlockedAt == nil ? Color.secondary : app.appearance.liveAccent)
                        .frame(width: 28)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.title).font(.subheadline.weight(.semibold))
                        if !item.description.isEmpty { Text(item.description).font(.caption).foregroundStyle(.secondary) }
                    }
                    Spacer()
                    Text("\(item.points) pts").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}
