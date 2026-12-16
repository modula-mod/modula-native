import SwiftUI
import UIKit

/// Year in Review entry card on the profile (P20). Own profile only; the
/// store decides visibility (December, or once a recap exists).
struct RecapEntryCard: View {
    let year: Int
    let onOpen: () -> Void

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 14)
                        .fill(RecapCardKind.cover.gradient)
                        .frame(width: 52, height: 52)
                    Image(systemName: "sparkles")
                        .font(.title3)
                        .foregroundStyle(.white)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text("Your \(String(year)) in Review")
                        .font(.headline)
                        .foregroundStyle(.primary)
                    Text("Your top posts, Moliboo moments and year in numbers.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(14)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 18))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Your \(String(year)) in Review")
        .accessibilityHint("Opens your shareable year in review")
    }
}

/// Full-screen recap viewer: swipe through up to 13 cards, share the current
/// card as a story-sized image, or share the whole review as a link.
struct RecapViewerView: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var selection = 0
    @State private var shareImage: UIImage?
    @State private var shareItem: ShareSheetItem?

    private var recap: YearRecap? { app.recap.recap }
    private var year: Int { app.recap.currentYear }

    var body: some View {
        Group {
            switch app.recap.state {
            case .idle, .loading:
                loadingView
            case .loaded:
                if let recap {
                    pager(recap)
                } else {
                    preparingView
                }
            case .unavailable:
                preparingView
            case .failed(let message):
                failedView(message)
            }
        }
        // Presented from this full-screen viewer, not the root: a root
        // sheet can be swallowed behind the cover.
        .modulaShareSheet(item: $shareItem)
        .task { await app.recap.loadIfNeeded(year: year) }
    }

    private var loadingView: some View {
        VStack(spacing: 16) {
            ProgressView()
            Text("Putting your \(String(year)) together…")
                .font(.headline)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(uiColor: .systemBackground))
        .overlay(alignment: .topLeading) { closeButton }
    }

    private var preparingView: some View {
        VStack(spacing: 14) {
            Image(systemName: "sparkles")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
            Text("Your \(String(year)) in Review is being prepared")
                .font(.headline)
                .multilineTextAlignment(.center)
            Text("Check back in December — your top posts, Moliboo moments and year in numbers will appear here.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
            Button("Try again") {
                Task { await app.recap.refresh(year: year) }
            }
            .buttonStyle(.bordered)
            .padding(.top, 8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(uiColor: .systemBackground))
        .overlay(alignment: .topLeading) { closeButton }
    }

    private func failedView(_ message: String) -> some View {
        VStack(spacing: 14) {
            Image(systemName: "exclamationmark.triangle")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
            Text("Could not load your year in review")
                .font(.headline)
                .multilineTextAlignment(.center)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
            Button("Try again") {
                Task { await app.recap.refresh(year: year) }
            }
            .buttonStyle(.bordered)
            .padding(.top, 8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(uiColor: .systemBackground))
        .overlay(alignment: .topLeading) { closeButton }
    }

    private func pager(_ recap: YearRecap) -> some View {
        let cards = recap.cards
        return VStack(spacing: 0) {
            HStack {
                closeButton
                Spacer()
                Text("\(min(selection + 1, cards.count)) of \(cards.count)")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("Card \(min(selection + 1, cards.count)) of \(cards.count)")
            }
            .padding(.horizontal, 20)
            .padding(.top, 12)

            // Segmented progress, one segment per card.
            HStack(spacing: 4) {
                ForEach(cards.indices, id: \.self) { index in
                    Capsule()
                        .fill(index <= selection ? Color.primary : Color.primary.opacity(0.25))
                        .frame(height: 3)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 10)

            TabView(selection: $selection) {
                ForEach(cards.indices, id: \.self) { index in
                    RecapCardView(card: cards[index], year: recap.year)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 16)
                        .tag(index)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .onChange(of: selection) { _, _ in renderShareImage(for: cards) }
            .onAppear { renderShareImage(for: cards) }

            shareRow(recap, card: card(at: selection, in: cards) ?? cards[0])
                .padding(.horizontal, 20)
                .padding(.bottom, 20)
        }
        .background(Color(uiColor: .systemBackground))
    }

    private func shareRow(_ recap: YearRecap, card: RecapCard) -> some View {
        HStack(spacing: 12) {
            if let shareImage {
                // The app defines its own SharePreview view, so SwiftUI's is
                // qualified; the item is a SwiftUI Image (Transferable), the
                // same pattern as the Studio photo share.
                let picture = Image(uiImage: shareImage)
                ShareLink(
                    item: picture,
                    preview: SwiftUI.SharePreview(card.title, image: picture)
                ) {
                    Label("Share this card", systemImage: "square.and.arrow.up")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 14))
                        .foregroundStyle(.white)
                }
                .accessibilityLabel("Share this card as an image")
            } else {
                Label("Preparing image…", systemImage: "square.and.arrow.up")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 14))
                    .foregroundStyle(.secondary)
            }
            if let url = recap.shareURL {
                Button {
                    shareItem = ShareSheetItem(.content(.init(
                        kind: .link, title: "Your year in review", url: url, access: .link)))
                } label: {
                    Label("Share review", systemImage: "link")
                        .font(.subheadline.weight(.semibold))
                        .padding(.vertical, 12)
                        .padding(.horizontal, 16)
                        .background(.quaternary, in: RoundedRectangle(cornerRadius: 14))
                        .foregroundStyle(.primary)
                }
                .accessibilityLabel("Share a link to your year in review")
            } else {
                // No share token yet: sharing a recap means creating one
                // first (POST /v1/me/recap/:year/share). The button creates
                // it; the ShareLink above then takes its place.
                Button {
                    Task { await app.recap.createShare() }
                } label: {
                    Label("Get share link", systemImage: "link")
                        .font(.subheadline.weight(.semibold))
                        .padding(.vertical, 12)
                        .padding(.horizontal, 16)
                        .background(.quaternary, in: RoundedRectangle(cornerRadius: 14))
                        .foregroundStyle(.primary)
                }
                .accessibilityLabel("Create a share link for your year in review")
            }
        }
    }

    private var closeButton: some View {
        Button {
            dismiss()
        } label: {
            Image(systemName: "xmark")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
                .frame(width: 34, height: 34)
                .background(.quaternary, in: Circle())
        }
        .padding(16)
        .accessibilityLabel("Close year in review")
    }

    /// Renders the current card to a 1080×1920 story-sized image. The export
    /// view is pure SwiftUI shapes and text (no remote image), so the render
    /// never depends on the network.
    private func renderShareImage(for cards: [RecapCard]) {
        guard let card = card(at: selection, in: cards) ?? cards.first else {
            shareImage = nil
            return
        }
        shareImage = RecapCardImageRenderer.image(for: card, year: year)
    }

    /// Bounds-checked card lookup (the `safe:` subscript in
    /// ModulaMediaViewer is private to that file).
    private func card(at index: Int, in cards: [RecapCard]) -> RecapCard? {
        cards.indices.contains(index) ? cards[index] : nil
    }
}

// MARK: - Card rendering

extension RecapCardKind {
    /// Fixed dark gradient per kind, so a card looks the same in light and
    /// dark mode — and identical again as a shared image.
    var gradient: LinearGradient {
        let stops: (Color, Color) = switch self {
        case .cover: (Color(red: 0.29, green: 0.16, blue: 0.71), Color(red: 0.55, green: 0.23, blue: 0.82))
        case .yearInNumbers: (Color(red: 0.05, green: 0.45, blue: 0.35), Color(red: 0.10, green: 0.65, blue: 0.45))
        case .topPosts: (Color(red: 0.05, green: 0.35, blue: 0.65), Color(red: 0.10, green: 0.55, blue: 0.75))
        case .topMolibooMoments: (Color(red: 0.55, green: 0.20, blue: 0.45), Color(red: 0.85, green: 0.35, blue: 0.30))
        case .mostPlayed: (Color(red: 0.75, green: 0.30, blue: 0.10), Color(red: 0.90, green: 0.55, blue: 0.15))
        case .topReel: (Color(red: 0.25, green: 0.20, blue: 0.60), Color(red: 0.45, green: 0.30, blue: 0.75))
        case .topReaction: (Color(red: 0.65, green: 0.15, blue: 0.25), Color(red: 0.85, green: 0.30, blue: 0.40))
        case .biggestFans: (Color(red: 0.60, green: 0.45, blue: 0.05), Color(red: 0.85, green: 0.65, blue: 0.15))
        case .firsts: (Color(red: 0.10, green: 0.45, blue: 0.60), Color(red: 0.25, green: 0.65, blue: 0.75))
        case .monthlyRhythm: (Color(red: 0.10, green: 0.50, blue: 0.45), Color(red: 0.15, green: 0.60, blue: 0.65))
        case .topHashtags: (Color(red: 0.35, green: 0.25, blue: 0.65), Color(red: 0.50, green: 0.40, blue: 0.80))
        case .milestones: (Color(red: 0.45, green: 0.35, blue: 0.10), Color(red: 0.65, green: 0.50, blue: 0.20))
        case .streaks: (Color(red: 0.70, green: 0.25, blue: 0.05), Color(red: 0.90, green: 0.45, blue: 0.10))
        case .mostViewed: (Color(red: 0.20, green: 0.30, blue: 0.50), Color(red: 0.35, green: 0.45, blue: 0.65))
        case .unknown: (Color(red: 0.25, green: 0.25, blue: 0.30), Color(red: 0.45, green: 0.45, blue: 0.55))
        }
        return LinearGradient(colors: [stops.0, stops.1], startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

/// Card content shared by the on-screen card and the share-image export.
/// `showImage` is false for the export: the remote image may not be loaded,
/// so the export uses the kind symbol instead and stays deterministic.
struct RecapCardContent: View {
    let card: RecapCard
    let year: Int
    var showImage: Bool = true

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Image(systemName: card.kind.symbol)
                    .font(.title2)
                    .foregroundStyle(.white.opacity(0.9))
                Spacer()
                Text("modula · \(String(year))")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.75))
            }
            Spacer()
            if showImage, let imageURL = card.imageURL {
                AsyncImage(url: imageURL) { phase in
                    switch phase {
                    case .success(let image):
                        // Find 545, bare AsyncImage leftover: only the
                        // decoded photo keeps its real colours under
                        // Smart Invert; the loading fill is chrome.
                        image
                            .resizable()
                            .scaledToFill()
                            .accessibilityIgnoresInvertColors(true)
                    default:
                        Color.white.opacity(0.12)
                    }
                }
                .frame(height: 180)
                .clipShape(RoundedRectangle(cornerRadius: 16))
                .padding(.bottom, 20)
            }
            if let badge = card.badge, !badge.isEmpty {
                Text(badge)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(.white.opacity(0.22), in: Capsule())
                    .padding(.bottom, 12)
            }
            if let value = card.value, !value.isEmpty {
                Text(value)
                    .font(.system(size: 44, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .minimumScaleFactor(0.6)
                    .padding(.bottom, 4)
            }
            Text(card.title)
                .font(.title2.weight(.bold))
                .foregroundStyle(.white)
                .lineLimit(3)
                .padding(.bottom, 6)
            if let subtitle = card.subtitle, !subtitle.isEmpty {
                Text(subtitle)
                    .font(.body)
                    .foregroundStyle(.white.opacity(0.85))
                    .lineLimit(4)
            }
            if !card.stats.isEmpty {
                LazyVGrid(
                    columns: [GridItem(.flexible()), GridItem(.flexible())],
                    alignment: .leading,
                    spacing: 16
                ) {
                    ForEach(card.stats, id: \.self) { stat in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(stat.value)
                                .font(.title3.weight(.bold))
                                .foregroundStyle(.white)
                            Text(stat.label)
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.8))
                        }
                    }
                }
                .padding(.top, 18)
            }
            if let label = card.label, !label.isEmpty {
                Text(label)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.75))
                    .padding(.top, 14)
            }
            Spacer()
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(card.kind.gradient)
        .clipShape(RoundedRectangle(cornerRadius: 24))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityText)
    }

    private var accessibilityText: String {
        var parts = [card.title]
        if let value = card.value { parts.append(value) }
        if let subtitle = card.subtitle { parts.append(subtitle) }
        if let badge = card.badge { parts.append(badge) }
        parts += card.stats.map { "\($0.label): \($0.value)" }
        return parts.joined(separator: ". ")
    }
}

/// On-screen card: fills the pager page.
struct RecapCardView: View {
    let card: RecapCard
    let year: Int

    var body: some View {
        RecapCardContent(card: card, year: year)
    }
}

/// Fixed 540×960 (×2 scale = 1080×1920) story-sized export of a card.
struct RecapCardShareView: View {
    let card: RecapCard
    let year: Int

    var body: some View {
        RecapCardContent(card: card, year: year, showImage: false)
            .frame(width: 540, height: 960)
    }
}

@MainActor
enum RecapCardImageRenderer {
    static func image(for card: RecapCard, year: Int) -> UIImage? {
        let renderer = ImageRenderer(content: RecapCardShareView(card: card, year: year))
        renderer.scale = 2
        return renderer.uiImage
    }
}
