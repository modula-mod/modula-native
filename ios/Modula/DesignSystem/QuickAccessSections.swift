import SwiftUI

/// Quick Access sections for the Modules Dock (U1 — Bottom-bar Quick Access).
///
/// The dock is a full-body panel: one surface carrying the Moliboo row, New
/// chat, search, chips, the full grid, recent chats and the More grid. Every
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

/// Your Moliboo, in the panel header: avatar + name + a short status line
/// from the same identity the Home "Moliboo says" card uses (the local mascot
/// kind + today's mood line — no new fetch). Tapping opens the Moliboo world.
/// Signed out, or with no Moliboo yet, the row reads "Meet your Moliboo" —
/// an honest empty state, never a fabricated Moliboo.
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
                        .accessibilityHidden(true)
                } else {
                    Image(systemName: "sparkles")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(app.appearance.liveAccent)
                        .frame(width: 48, height: 48)
                        .background(app.appearance.liveAccent.opacity(0.14),
                                    in: RoundedRectangle(cornerRadius: ModulaRadius.medium, style: .continuous))
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: ModulaSpacing.hairline) {
                    // Named for the place, not only the companion: a row
                    // headed "Mochi" over a mood line read as a status
                    // strip, and the World behind it went unfound
                    // (2026-12-11 phone check). This card is in the panel
                    // header unconditionally, so it is the entry no tab
                    // or Home customisation can remove.
                    Text(MolibooWorldEntry.title)
                        .font(.headline)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(kind.map { "\($0.name) · \(dayMood.line)" }
                         ?? "Your Moliboo is waiting to meet you.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .padding(ModulaSpacing.sm)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.05),
                        in: RoundedRectangle(cornerRadius: ModulaRadius.large, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: ModulaRadius.large, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(kind.map { "\(MolibooWorldEntry.title), \($0.name)" } ?? MolibooWorldEntry.title)
        .accessibilityHint(MolibooWorldEntry.blurb)
        .accessibilityIdentifier("quickaccess.moliboo")
    }
}

// MARK: - New chat

/// The panel's one primary action: a Teal pill in the header trailing, next
/// to the close button (the ModulaSheet primary-action pattern — never a bare
/// icon circle). Opens the existing new-conversation entry, the same one the
/// composer uses; no new route.
struct QuickAccessNewChatButton: View {
    let closePanel: () -> Void
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        Button {
            closePanel()
            app.navigation.open(.messages(.new))
            HapticEngine.shared.play(.navigation)
        } label: {
            Label("New chat", systemImage: "square.and.pencil")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .frame(minHeight: 36)
                .background(app.appearance.liveAccent, in: Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("New chat")
        .accessibilityIdentifier("quickaccess.new")
    }
}

// MARK: - Recent chats

/// Up to 3 recent conversations — title + relative time, opening exactly
/// like the inbox does. Reads the in-memory messaging store only; omitted
/// entirely when there are no recent conversations (no empty shell).
struct QuickAccessRecentChats: View {
    let closePanel: () -> Void
    @Environment(AppEnvironment.self) private var app

    private var recent: [Conversation] {
        Array(app.messaging.inboxConversations(includeArchived: false, includeHidden: false).prefix(3))
    }

    var body: some View {
        let recent = self.recent
        if !recent.isEmpty {
            VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
                Text("Recent chats")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("quickaccess.recent.title")
                VStack(spacing: 0) {
                    ForEach(recent) { conversation in
                        Button {
                            closePanel()
                            app.navigation.open(.messages(.conversation(conversation.id)))
                            HapticEngine.shared.play(.navigation)
                        } label: {
                            HStack(spacing: ModulaSpacing.sm) {
                                VStack(alignment: .leading, spacing: ModulaSpacing.hairline) {
                                    Text(conversation.title)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                    Text(ConversationRow.relative(conversation.updatedAt))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 0)
                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.tertiary)
                                    .accessibilityHidden(true)
                            }
                            .padding(.vertical, 8)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(conversation.title), \(ConversationRow.relative(conversation.updatedAt))")
                        .accessibilityHint("Opens the conversation")
                        .accessibilityIdentifier("quickaccess.recent.chat.\(conversation.id)")
                    }
                }
            }
        }
    }
}

// MARK: - More grid

/// Two columns of large rounded cards: Modula's destinations, each a link to
/// a surface that already exists. Every tile closes the dock first, then
/// navigates (the existing closePanel + open pattern, with the .navigation
/// haptic). No tile re-implements a destination.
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
        VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
            Text("More")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("quickaccess.more.title")
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 2), spacing: 12) {
                ForEach(tiles) { tile in
                    Button {
                        closePanel()
                        app.navigation.open(tile.route)
                        HapticEngine.shared.play(.navigation)
                    } label: {
                        HStack(spacing: ModulaSpacing.sm) {
                            Image(systemName: tile.symbol)
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(app.appearance.liveAccent)
                                .frame(width: 36, height: 36)
                                .background(app.appearance.liveAccent.opacity(0.14),
                                            in: RoundedRectangle(cornerRadius: ModulaRadius.medium, style: .continuous))
                            Text(tile.title)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
                        // A plain surface, not glass: the panel is a surface,
                        // and glass stays on the search capsule + explore banner.
                        .background(Color.primary.opacity(0.05),
                                    in: RoundedRectangle(cornerRadius: ModulaRadius.large, style: .continuous))
                        .contentShape(RoundedRectangle(cornerRadius: ModulaRadius.large, style: .continuous))
                    }
                    .buttonStyle(ModulaPressStyle(scale: 0.97, haptic: nil))
                    .accessibilityLabel(tile.title)
                    .accessibilityIdentifier("quickaccess.more.\(tile.id)")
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
