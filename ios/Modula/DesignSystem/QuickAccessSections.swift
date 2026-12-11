import SwiftUI

/// Quick Access sections for the Modules Dock (U1 — Bottom-bar Quick Access).
///
/// The dock is a full-body panel: one surface carrying the Moliboo, New
/// chat, the modules, recent chats and More as one list of plain rows
/// (2026-12-11 — no cards, no pill grid, no filled hero). Every
/// section reads stores that are already
/// loaded — opening the panel triggers no new network fetch — and every tile
/// opens an existing route after closing the dock first.
///
/// Section 13 decisions (recorded in the PR body):
/// - Q2 Panels: no tile in v1 — no Panels route or Product Hub panels
///   collection exists, so there is no honest destination.
/// - Q3 Forge: always opens the Product Hub developer section. No Builder
///   Module id exists in the client or the server repo, so an installed-check
///   cannot be evaluated honestly; the developer section is where the Builder
///   Module will live when it ships.
/// - Q4 Recent chats: yes, max 3, in-memory only.
/// - Q6 iPad/landscape: superseded — the dock is a full-body panel on every
///   width (Andrei, 2026-12-06; see SpatialDockLayer). The 600 pt cap is gone.
/// - Q7 New chat: one primary action, the existing new-conversation entry
///   (`.messages(.new)`). It opens the new-conversation picker, not a
///   Moliboo chat directly — the Moliboo chat lives in the Moliboo world,
///   reached via the Moliboo row below.
/// - Q8 Games: always shown, never gated (Andrei, 2026-12-04).

// MARK: - Moliboo row

/// Moliboo World, first in the list: your Moliboo's figure, from the same
/// identity the Home card uses (the local mascot kind + today's mood for the
/// pose — no new fetch). The mood sentence is gone from here: Andrei filmed
/// it three times in six seconds, and a row is a place to go, not a card to
/// read. Tapping opens Moliboo World. Signed out, or with no Moliboo yet,
/// the sparkles stand in for the figure — never a fabricated Moliboo.
struct QuickAccessMolibooRow: View {
    let closePanel: () -> Void
    @Environment(AppEnvironment.self) private var app
    @AppStorage(ModulaMascotSettings.kindKey) private var mascotKindRaw = ModulaMascotKind.pip.rawValue

    var body: some View {
        // Signed out there is no "your Moliboo" to show, even though the
        // local mascot kind still has a default.
        let kind = app.auth.isSignedIn ? ModulaMascotKind(rawValue: mascotKindRaw) : nil
        let dayMood = MolibooDayMood.resolve(now: Date(), kind: kind, streak: MascotProgressStore.shared.streak)
        Button {
            closePanel()
            app.navigation.open(MolibooWorldEntry.route)
            HapticEngine.shared.play(.navigation)
        } label: {
            HStack(spacing: ModulaSpacing.sm) {
                if let kind {
                    ModulaMascotFigure(kind: kind, pose: .still(dayMood.mascotMood), size: 24)
                        .frame(width: 28)
                        .accessibilityHidden(true)
                } else {
                    Image(systemName: "sparkles")
                        .font(.system(size: 17))
                        .foregroundStyle(.primary)
                        .frame(width: 28)
                        .accessibilityHidden(true)
                }
                // Named for the place, not only the companion (#589): a
                // row headed with the Moliboo's name read as a status
                // strip and the World behind it went unfound. Still one
                // plain row at the list's weight — no card, no mood line.
                Text(MolibooWorldEntry.title)
                    .font(.body)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .frame(minHeight: 50)
            .contentShape(Rectangle())
        }
        .buttonStyle(.panelRow)
        .accessibilityLabel(kind.map { "\(MolibooWorldEntry.title), \($0.name)" } ?? MolibooWorldEntry.title)
        .accessibilityHint(MolibooWorldEntry.blurb)
        .accessibilityIdentifier("quickaccess.moliboo")
    }
}

// MARK: - New chat

/// New chat as a row, at the same weight as everything around it. It was the
/// panel's one filled green pill — the brightest thing on a Modules panel,
/// for the one thing nobody opened Modules to do. Opens the existing
/// new-conversation entry; no new route.
struct QuickAccessNewChatButton: View {
    let closePanel: () -> Void
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        PanelNavRow(symbol: "square.and.pencil", title: "New chat",
                    identifier: "quickaccess.new") {
            closePanel()
            app.navigation.open(.messages(.new))
            HapticEngine.shared.play(.navigation)
        }
    }
}

// MARK: - Recent chats

/// Up to 3 recent conversations — title and a quiet relative time, opening
/// exactly like the inbox does. Reads the in-memory messaging store only;
/// omitted entirely when there are no recent conversations (no empty shell).
struct QuickAccessRecentChats: View {
    let closePanel: () -> Void
    @Environment(AppEnvironment.self) private var app

    private var recent: [Conversation] {
        Array(app.messaging.inboxConversations(includeArchived: false, includeHidden: false).prefix(3))
    }

    var body: some View {
        let recent = self.recent
        if !recent.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                PanelSectionTitle(title: "Recent chats", identifier: "quickaccess.recent.title")
                ForEach(recent) { conversation in
                    Button {
                        closePanel()
                        app.navigation.open(.messages(.conversation(conversation.id)))
                        HapticEngine.shared.play(.navigation)
                    } label: {
                        HStack(spacing: ModulaSpacing.sm) {
                            Text(conversation.title)
                                .font(.body)
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Spacer(minLength: 0)
                            Text(ConversationRow.relative(conversation.updatedAt))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        .frame(minHeight: 50)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.panelRow)
                    .accessibilityLabel("\(conversation.title), \(ConversationRow.relative(conversation.updatedAt))")
                    .accessibilityHint("Opens the conversation")
                    .accessibilityIdentifier("quickaccess.recent.chat.\(conversation.id)")
                }
            }
        }
    }
}

// MARK: - More

/// Modula's other destinations as rows: an icon, a name, and a link to a
/// surface that already exists. Seven identical grey pills in a two-column
/// grid said less and took three times the room. Every row closes the dock
/// first, then navigates (the existing closePanel + open pattern, with the
/// .navigation haptic). No row re-implements a destination.
struct QuickAccessMoreGrid: View {
    let closePanel: () -> Void
    @Environment(AppEnvironment.self) private var app

    private struct Tile: Identifiable {
        let id: String
        let title: String
        let symbol: String
        let route: AppRoute
    }

    /// Games is always shown (Q8, decided by Andrei 2026-12-04: games are
    /// live from launch, never hidden). Panels is deferred to v2: no Panels
    /// route exists. Forge opens the Product Hub developer section — the
    /// Builder Module has no client-visible id yet (see the file header).
    /// Extensions opens Settings › Chats › Previews, the page that holds the
    /// Browser extensions entry (there is no dedicated extensions route).
    private var tiles: [Tile] {
        [
            Tile(id: "modules", title: "Modules", symbol: "shippingbox",
                 route: .productHub(.collection(.modules))),
            Tile(id: "games", title: "Games", symbol: "gamecontroller",
                 route: .productHub(.gubic)),
            Tile(id: "forge", title: "Forge", symbol: "hammer",
                 route: .productHub(.collection(.developer))),
            Tile(id: "extensions", title: "Extensions", symbol: "puzzlepiece.extension",
                 route: .settings(.chats(.previews))),
            Tile(id: "studio", title: "Studio", symbol: "square.and.pencil",
                 route: .developer(.studio)),
            Tile(id: "saved", title: "Saved", symbol: "bookmark",
                 route: .saved(.root)),
            Tile(id: "settings", title: "Settings", symbol: "gearshape",
                 route: .settings(.root)),
        ]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PanelSectionTitle(title: "More", identifier: "quickaccess.more.title")
            ForEach(tiles) { tile in
                PanelNavRow(symbol: tile.symbol, title: tile.title,
                            identifier: "quickaccess.more.\(tile.id)") {
                    closePanel()
                    app.navigation.open(tile.route)
                    HapticEngine.shared.play(.navigation)
                }
            }
        }
    }
}

// MARK: - Bar grabber mark

/// The visible affordance for the swipe-up on the Tools accessory: a small
/// grabber at the top centre of the bar, marking where the dock grows from.
/// Visual only — it never takes taps (the gesture keeps ownership) — and it
/// stretches once, the first time the bar appears after the app updates.
/// The minimised inline accessory already has its own chevron affordance,
/// so the mark lives on the full accessory only.
struct QuickAccessBarGrabber: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("quickaccess.barGrabberShown.v1") private var shown = false
    @State private var stretched = false

    var body: some View {
        Capsule()
            .fill(.secondary.opacity(0.45))
            .frame(width: stretched ? 46 : 36, height: 5)
            .padding(.top, 3)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .task {
                guard !shown, !ModulaEffectGate.reduceMotion(reduceMotion) else { return }
                try? await Task.sleep(for: .milliseconds(320))
                withAnimation(.spring(response: 0.3, dampingFraction: 0.55)) { stretched = true }
                try? await Task.sleep(for: .milliseconds(220))
                withAnimation(.spring(response: 0.42, dampingFraction: 0.7)) { stretched = false }
                shown = true
            }
    }
}
