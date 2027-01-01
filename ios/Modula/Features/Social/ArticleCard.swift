import SwiftUI

// MARK: - Article card in the feed (P12)
//
// A long-form post in the feed is a card, not a wall of text: header image,
// "Article" badge + reading time, title, excerpt, and a "Read article" tap
// that opens the immersive reader. Long posts (10,000-char text, kind
// "long-post") keep the standard text rendering — PostBody already collapses
// them with "Show more" and a reading-time label — so this card is only for
// posts that carry an article payload.

struct ArticleCard: View {
    let post: SocialPost
    var onOpen: () -> Void

    @Environment(AppEnvironment.self) private var app
    @Environment(\.modulaFramelessFeedPost) private var frameless

    private var article: SocialArticle? { post.article }

    var body: some View {
        if let article {
            Button(action: onOpen) {
                VStack(alignment: .leading, spacing: 10) {
                    if let headerImage = article.headerImage, let url = headerImage.url {
                        ModulaRemoteImage(url: url, cacheKey: "article:\(post.id):header", maximumPixelSize: 1_200) { phase in
                            switch phase {
                            case .success(let image):
                                Image(uiImage: image)
                                    .resizable()
                                    .scaledToFill()
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 180)
                                    .clipped()
                            case .loading:
                                RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous)
                                    .fill(Color.primary.opacity(0.06))
                                    .frame(height: 180)
                            case .failure:
                                EmptyView()
                            }
                        }
                        .accessibilityLabel(headerImage.altText ?? "Article header image")
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: ModulaSpacing.xs) {
                            Label("Article", systemImage: "doc.richtext")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(app.appearance.liveAccent)
                            Text(article.readingLabel)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .accessibilityIdentifier("article.card.readingTime")
                            if article.imageCount > 0 {
                                Label("\(article.imageCount)", systemImage: "photo")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .accessibilityLabel("\(article.imageCount) images")
                            }
                        }
                        Text(ModulaRichText.plainText(article.title))
                            .font(.headline)
                            .foregroundStyle(.primary)
                            .multilineTextAlignment(.leading)
                            .lineLimit(3)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("article.card.title")
                        if !article.excerpt.isEmpty {
                            Text(article.excerpt)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.leading)
                                .lineLimit(3)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityIdentifier("article.card.excerpt")
                        }
                        if !article.coAuthors.isEmpty {
                            ArticleBylineView(owner: post.author, coAuthors: article.coAuthors.map(\.profile), avatarSize: 20)
                        }
                        HStack(spacing: 4) {
                            Text("Read article")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(app.appearance.liveAccent)
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(app.appearance.liveAccent)
                        }
                        .accessibilityIdentifier("article.card.open")
                    }
                    .padding(.horizontal, 2)
                }
            }
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(frameless ? Color.clear : Color.primary.opacity(0.04))
            .clipShape(RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous)
                    .stroke(Color.primary.opacity(0.08))
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(articleAccessibilityLabel(article))
            .accessibilityHint("Opens the article reader")
            .accessibilityIdentifier("article.card.\(post.id)")
        }
    }

    private func articleAccessibilityLabel(_ article: SocialArticle) -> String {
        var parts = ["Article"]
        if !article.title.isEmpty { parts.append(ModulaRichText.plainText(article.title)) }
        parts.append(article.readingLabel)
        if !article.excerpt.isEmpty { parts.append(article.excerpt) }
        return parts.joined(separator: ". ")
    }
}
