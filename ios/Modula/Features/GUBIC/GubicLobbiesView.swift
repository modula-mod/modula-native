import SwiftUI

/// Lobby list, create, join-by-code and a live lobby room over the GUBIC lobby WebSocket.
struct GubicLobbiesView: View {
    let gameId: String
    let gameTitle: String
    let store: GubicStore

    @Environment(AppEnvironment.self) private var app
    @State private var lobbies: [GubicLobby] = []
    @State private var state: GubicLoadState = .idle
    @State private var code = ""
    @State private var title = ""
    @State private var invite = false
    @State private var size = 4
    @State private var error: String?
    @State private var room: GubicLobby?

    private var maxSize: Int { store.capabilities.lobbySize ?? 8 }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: ModulaSpacing.lg) {
                if let error { Text(error).font(.footnote).foregroundStyle(.red) }
                joinCard
                createCard
                Text("Open lobbies").font(.title3.bold())
                if state == .loading && lobbies.isEmpty {
                    ModulaLoadingState(title: "Loading lobbies…")
                } else if state != .loaded {
                    GubicStateView(state: state, emptyTitle: "", emptyMessage: "", retry: { Task { await load() } })
                } else if lobbies.isEmpty {
                    GubicStateView(state: .loaded, emptyTitle: "No open lobbies", emptyMessage: "Create one and share the code with friends.",
                                   symbol: "person.3", retry: { Task { await load() } })
                } else {
                    ForEach(lobbies) { lobby in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(lobby.title).font(.headline)
                                Text("\(lobby.playerCount)/\(lobby.maxPlayers) players").font(.subheadline).foregroundStyle(.secondary)
                            }
                            Spacer()
                            GubicAccentButton(title: "Join", compact: true) { Task { await run { room = try await store.joinLobby(id: lobby.id) } } }
                        }
                    }
                }
            }
            .padding(.horizontal, ModulaLayout.contentInset)
            .padding(.bottom, 140)
        }
        .navigationTitle("Lobbies")
        .navigationBarTitleDisplayMode(.inline)
        .modulaCanvas()
        .task { await load() }
        .sheet(item: $room) { lobby in
            Group {
                // Shared-sheet step 5.
                ModulaSheet(sizing: .full) {
                    NavigationStack { GubicLobbyRoomView(lobby: lobby, gameTitle: gameTitle, store: store) }
                }
            }
            .modulaSheetStyle()
        }
    }

    private var joinCard: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
            Text("Join with a code").font(.headline)
            HStack {
                TextField("6-character code", text: $code)
                    .textInputAutocapitalization(.characters).autocorrectionDisabled()
                    .font(.body.monospaced())
                    .padding(.horizontal, ModulaSpacing.md).frame(minHeight: 44)
                    .modulaGlass(in: Capsule(), interactive: false)
                    .accessibilityIdentifier("gubic.lobby.code")
                GubicAccentButton(title: "Join", compact: true) {
                    Task { await run { room = try await store.joinLobby(code: code.trimmingCharacters(in: .whitespaces).uppercased()) } }
                }
                .disabled(code.trimmingCharacters(in: .whitespaces).count != 6)
            }
        }
    }

    private var createCard: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
            Text("Create a lobby").font(.headline)
            TextField("Lobby name", text: $title)
                .padding(.horizontal, ModulaSpacing.md).frame(minHeight: 44)
                .modulaGlass(in: Capsule(), interactive: false)
            Toggle("Invite only", isOn: $invite)
            Stepper("Up to \(size) players", value: $size, in: 2...max(2, maxSize))
            if store.capabilities.loaded, maxSize < 16 {
                GubicPremiumNote(text: "Your plan hosts up to \(maxSize) players. Larger lobbies come with Modula Plus and Horizon.")
            }
            ModulaButton(title: "Create lobby", symbol: "plus") {
                Task { await run { room = try await store.createLobby(gameId: gameId, title: title.isEmpty ? "\(gameTitle) lobby" : title, invite: invite, maxPlayers: size) } }
            }
            .accessibilityIdentifier("gubic.lobby.create")
        }
        .padding(ModulaSpacing.md)
        .modulaGlass(in: RoundedRectangle(cornerRadius: ModulaRadius.large, style: .continuous), interactive: false)
    }

    private func load() async {
        state = .loading
        do { lobbies = try await store.lobbies(gameId: gameId); state = .loaded } catch { state = .from(error) }
    }

    private func run(_ work: () async throws -> Void) async {
        do { try await work(); error = nil; await load() } catch {
            self.error = (error as? APIError)?.userFacingMessage ?? error.localizedDescription
        }
    }
}

struct GubicLobbyRoomView: View {
    @State var lobby: GubicLobby
    let gameTitle: String
    let store: GubicStore

    @Environment(\.dismiss) private var dismiss
    @Environment(AppEnvironment.self) private var app
    @State private var socket: URLSessionWebSocketTask?
    @State private var live = false
    @State private var error: String?
    @State private var leaving = false
    @State private var leaveError: String?

    private var me: GubicLobby.Member? { lobby.members.first { $0.isYou } }

    /// X find 815: the real server join code, unchanged on screen and in
    /// selection, marked so VoiceOver spells it character by character
    /// instead of reading it as a word or a number. No inserted spaces,
    /// which would harm Voice Control and Braille.
    static func spelledOutCode(_ code: String) -> AttributedString {
        var text = AttributedString(code)
        text.accessibilitySpeechSpellsOutCharacters = true
        return text
    }

    var body: some View {
        List {
            Section {
                LabeledContent("Game", value: gameTitle)
                LabeledContent("Status", value: lobby.status.capitalized)
                if let code = lobby.joinCode {
                    LabeledContent("Code") {
                        Text(Self.spelledOutCode(code))
                            .font(.body.monospaced().weight(.semibold))
                            .textSelection(.enabled)
                    }
                }
                LabeledContent("Updates", value: live ? "Live" : "Refresh to update")
            }
            Section("Players \(lobby.playerCount)/\(lobby.maxPlayers)") {
                ForEach(lobby.members, id: \.handle) { member in
                    HStack {
                        Text("@\(member.handle)\(member.isYou ? " (you)" : "")")
                        Spacer()
                        if member.role == "host" { Text("Host").foregroundStyle(.secondary) }
                        else { Image(systemName: member.ready ? "checkmark.circle.fill" : "circle").foregroundStyle(member.ready ? app.appearance.liveAccent : .secondary) }
                    }
                }
            }
            if let error { Section { Text(error).foregroundStyle(.red) } }
            // Audit 8: there is no client launch/bridge into shared gameplay
            // yet, and the server's start is irreversible — it marks the
            // lobby in game and nobody can play or reopen it. So the room
            // makes no start promise and never sends that request; it says
            // plainly what a lobby can do today.
            Section {
                Label {
                    Text(GubicLobbyHonesty.gameplayNote)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } icon: {
                    Image(systemName: "gamecontroller")
                        .foregroundStyle(.secondary)
                }
            }
            Section {
                if !lobby.isHost, let me {
                    ModulaButton(title: me.ready ? "Not ready" : "Ready", symbol: me.ready ? "xmark" : "checkmark") {
                        act { try await store.setReady(lobby.id, ready: !me.ready) }
                    }
                }
                if let leaveError {
                    Text(leaveError).font(.footnote).foregroundStyle(.red)
                }
                GubicAccentButton(
                    title: leaveError == nil
                        ? (lobby.isHost ? "Close lobby" : "Leave lobby")
                        : (lobby.isHost ? "Try closing again" : "Try leaving again"),
                    symbol: "rectangle.portrait.and.arrow.right"
                ) {
                    Task { await leave() }
                }
                .disabled(leaving)
                .accessibilityIdentifier("gubic.lobby.leave")
            }
            .listRowBackground(Color.clear)
        }
        .navigationTitle(lobby.title)
        .navigationBarTitleDisplayMode(.inline)
        .modulaRefreshable { await refresh() }
        .interactiveDismissDisabled(leaving)
        .task { await connect() }
        .onDisappear { socket?.cancel(with: .goingAway, reason: nil) }
    }

    private func act(_ work: @escaping () async throws -> GubicLobby?) {
        Task {
            do { if let updated = try await work() { lobby = updated }; error = nil } catch {
                self.error = (error as? APIError)?.userFacingMessage ?? error.localizedDescription
            }
        }
    }

    /// Audit 8: the room closes only when the server confirms the leave.
    /// A failed request keeps the room open, says so, and the same button
    /// retries — dismissing anyway would claim a leave that never happened.
    private func leave() async {
        guard !leaving else { return }
        leaving = true
        let failure = await GubicLobbyHonesty.attemptLeave(isHost: lobby.isHost) {
            try await store.leaveLobby(lobby.id)
        }
        leaving = false
        if let failure {
            leaveError = failure
        } else {
            leaveError = nil
            dismiss()
        }
    }

    private func refresh() async {
        if let updated = try? await store.lobby(lobby.id) { lobby = updated }
    }

    /// Live updates: the server pushes revision notices; the room refetches the authoritative lobby.
    private func connect() async {
        guard let request = try? await store.lobbySocketRequest(lobby.id) else { return }
        let task = URLSession.shared.webSocketTask(with: request)
        socket = task
        task.resume()
        while !Task.isCancelled {
            guard let message = try? await task.receive() else { live = false; return }
            live = true
            guard case .string(let text) = message, let data = text.data(using: .utf8),
                  let event = try? JSONDecoder().decode(JSONValue.self, from: data), let type = event["type"]?.string else { continue }
            switch type {
            case "lobby.updated", "lobby.started": await refresh()
            case "lobby.closed": await refresh(); live = false
            default: break
            }
        }
    }
}

/// Audit 8 honesty rules for the lobby room, kept testable away from the view.
enum GubicLobbyHonesty {
    static let gameplayNote =
        "Shared gameplay isn’t available in the app yet, so a lobby can’t start a game. "
        + "You can gather players and share the code here."

    /// Runs the leave request. Returns nil only when the server accepted it
    /// (the caller may dismiss); otherwise the message to show while the
    /// room stays open for a retry.
    // MainActor throughout: the caller is a SwiftUI view and GubicStore is
    // main-actor isolated, so the work closure captures non-Sendable
    // main-actor state and must not be sent to a nonisolated function.
    @MainActor
    static func attemptLeave(isHost: Bool, _ work: @MainActor () async throws -> Void) async -> String? {
        do {
            try await work()
            return nil
        } catch {
            let detail = (error as? APIError)?.userFacingMessage ?? error.localizedDescription
            return isHost
                ? "The lobby couldn’t be closed, so it is still open. \(detail)"
                : "You couldn’t leave, so you are still in this lobby. \(detail)"
        }
    }
}

struct GubicPremiumNote: View {
    let text: String
    @Environment(AppEnvironment.self) private var app
    var body: some View {
        HStack(alignment: .top, spacing: ModulaSpacing.sm) {
            Image(systemName: "sparkles").foregroundStyle(.primary)
            VStack(alignment: .leading, spacing: ModulaSpacing.xxs) {
                Text(text).font(.footnote)
                Button("What's in Modula Premium") { app.navigation.open(.settings(.premium(.compare))) }
                    .font(.footnote.weight(.semibold)).foregroundStyle(.primary)
                    .frame(minHeight: 44)
            }
        }
        .padding(ModulaSpacing.sm)
        .modulaGlass(in: RoundedRectangle(cornerRadius: ModulaRadius.medium, style: .continuous), interactive: false)
    }
}
