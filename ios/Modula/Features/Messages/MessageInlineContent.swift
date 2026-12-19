@preconcurrency import LinkPresentation
import AVKit
import SwiftUI
import Photos
import UIKit

/// The first web link in a chat message, classified for inline display.
/// Settings → Chats: "Preview media inline" shows image links as images and
/// "Link previews" fetches a rich preview (title/icon) for other links. With both
/// off — or with Data saver on for link previews — nothing is fetched.
enum MessageInlineContent: Equatable, Sendable {
    case image(URL)
    /// A direct video file link (.mp4/.mov/.m4v): a poster tile that plays full screen.
    case video(URL)
    case link(URL)

    private static let imageExtensions: Set<String> = ["jpg", "jpeg", "png", "gif", "webp", "heic", "avif"]
    private static let videoExtensions: Set<String> = ["mp4", "mov", "m4v"]

    /// One shared detector (NSDataDetector matching is thread-safe) + a bounded memo: the inbox
    /// filters, thread search scopes and every bubble render ask for the same strings repeatedly.
    nonisolated(unsafe) private static let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
    nonisolated(unsafe) private static var urlMemo: [String: URL?] = [:]
    private static let memoLock = NSLock()

    static func firstURL(in text: String) -> URL? {
        // Find 253a B1: display detection only (encryption untouched). A
        // link inside a spoiler or details body must not become an inline
        // image, a link preview, or an inbox/search link hit.
        let text = ModulaRichText.redactingHiddenContent(in: text)
        // Cheap reject: no dot and no scheme, no web link.
        guard text.contains(".") || text.contains("://"), let detector else { return nil }
        memoLock.lock()
        if let hit = urlMemo[text] { memoLock.unlock(); return hit }
        memoLock.unlock()
        let range = NSRange(text.startIndex..., in: text)
        let url = detector.matches(in: text, options: [], range: range)
            .compactMap(\.url)
            .first { $0.scheme == "https" || $0.scheme == "http" }
        memoLock.lock()
        if urlMemo.count > 600 { urlMemo.removeAll(keepingCapacity: true) }
        urlMemo[text] = .some(url)
        memoLock.unlock()
        return url
    }

    static func classify(_ url: URL) -> MessageInlineContent {
        let ext = url.pathExtension.lowercased()
        if imageExtensions.contains(ext) { return .image(url) }
        if videoExtensions.contains(ext) { return .video(url) }
        return .link(url)
    }

    static func detect(
        in text: String,
        inlineMedia: Bool = ModulaPreferences.chatInlineMedia,
        linkPreviews: Bool = ModulaPreferences.chatLinkPreviews
    ) -> MessageInlineContent? {
        guard let url = firstURL(in: text) else { return nil }
        switch classify(url) {
        case .image(let image): return inlineMedia ? .image(image) : (linkPreviews ? .link(image) : nil)
        case .video(let video): return inlineMedia ? .video(video) : (linkPreviews ? .link(video) : nil)
        case .link(let link): return linkPreviews ? .link(link) : nil
        }
    }
}

/// A GIF carried in chat text. Chat has no media field on the wire --
/// plain and end-to-end encrypted sends are the same single string -- so
/// a picked GIF travels as its provider URL on its own, exactly as it
/// always has. This is the one place that recognises it again, so the
/// composer can stage it as artwork, the bubble can animate it instead
/// of printing the address, and a preview can say "GIF". Only a whole
/// whitespace-separated web address counts, and never one touching a
/// hidden spoiler or details run.
enum ChatGifLink {
    /// Paths on a provider host that no image decoder can draw. Giphy
    /// serves the same item as .gif, .mp4 and more, so the host alone
    /// never makes a video rendition a GIF: it stays a video link.
    private static let nonImageExtensions: Set<String> = [
        "mp4", "mov", "m4v", "webm", "mkv", "avi", "mp3", "m4a", "wav", "ogg",
        "json", "html", "htm", "txt", "xml", "pdf", "zip", "js", "css",
    ]

    static func isGIF(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        if ext == "gif" { return true }
        guard !nonImageExtensions.contains(ext) else { return false }
        // The Greenfield GIF proxy serves Giphy; its renditions are not
        // promised a .gif path, so the provider media hosts count too.
        guard let host = url.host()?.lowercased() else { return false }
        if host == "i.giphy.com" { return true }
        guard host.hasSuffix(".giphy.com") else { return false }
        let label = host.dropLast(".giphy.com".count)
        return label == "media" || (label.hasPrefix("media") && label.dropFirst(5).allSatisfy(\.isNumber))
    }

    static func url(fromToken token: String) -> URL? {
        guard let url = URL(string: token), url.scheme == "https" || url.scheme == "http",
              url.host() != nil, isGIF(url) else { return nil }
        return url
    }

    private static let tokenRegex = try! NSRegularExpression(pattern: #"\S+"#)

    /// The first visible GIF address and the text without it. One GIF per
    /// message is the composer's rule; any further address stays in the
    /// text, where the link renderer shortens it as before.
    static func extractingFirst(from text: String) -> (url: URL, text: String)? {
        guard text.contains("http") else { return nil }
        let ns = text as NSString
        let hidden = ModulaMarkup.hiddenContentRanges(in: text)
        for match in tokenRegex.matches(in: text, range: NSRange(location: 0, length: ns.length))
        where !hidden.contains(where: { NSIntersectionRange($0, match.range).length > 0 }) {
            guard let url = url(fromToken: ns.substring(with: match.range)) else { continue }
            let rest = NSMutableString(string: text)
            rest.replaceCharacters(in: match.range, with: hidden.isEmpty ? "" : " ")
            return (url, (rest as String).trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return nil
    }

    /// Every visible GIF address taken out, and how many there were,
    /// for the surfaces that show words only (the send fly-in, the
    /// Translation popover). A second typed address is still an
    /// address there, never words; a hidden one stays in its run.
    static func removingAll(from text: String) -> (count: Int, text: String) {
        var rest = text
        var count = 0
        while let found = extractingFirst(from: rest) {
            rest = found.text
            count += 1
        }
        return (count, rest)
    }
}

/// What a chat bubble actually draws for one message body: words with
/// sticker tokens and a rendered GIF address taken out, the stickers
/// this build can draw, how many it cannot, and the inline content.
/// With inline media off the GIF address stays in the words (shortened
/// by the link renderer) and the usual link-preview rule applies.
/// The font a message body renders in. Bodies are other people's
/// words, and they must always render: when a body carries scripts
/// the reader's chosen display design has no glyphs for — kana and
/// the halfwidth forms kaomoji are built from, CJK, Hangul — those
/// characters came out as missing-glyph "?" boxes (B7). Such bodies
/// render in the full-coverage system font instead; ordinary bodies
/// keep the reader's design untouched.
enum MessageBodyFont {
    static func needsFullCoverage(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            switch scalar.value {
            case 0x1100...0x11FF,   // Hangul Jamo
                 0x2E80...0x9FFF,   // CJK radicals, kana, unified ideographs
                 0xA960...0xA97F,   // Hangul Jamo Extended-A
                 0xAC00...0xD7AF,   // Hangul syllables
                 0xF900...0xFAFF,   // CJK compatibility ideographs
                 0xFE30...0xFE4F,   // CJK compatibility forms
                 0xFF00...0xFF9F,   // Fullwidth forms and halfwidth katakana
                 0xFFE0...0xFFE6,   // Fullwidth signs
                 0x20000...0x2FA1F: // CJK extensions, compatibility supplement
                return true
            default:
                return false
            }
        }
    }

    static func font(for text: String) -> Font {
        needsFullCoverage(text) ? .system(.body, design: .default) : .body
    }
}

struct MessageDisplayContent: Equatable {
    let text: String
    let stickers: [ModulaLocalSticker]
    let unavailableStickerCount: Int
    let inline: MessageInlineContent?

    static func resolve(
        body: String,
        inlineMedia: Bool = ModulaPreferences.chatInlineMedia,
        linkPreviews: Bool = ModulaPreferences.chatLinkPreviews
    ) -> MessageDisplayContent {
        let parsed = ModulaLocalSticker.parse(body)
        if inlineMedia, let gif = ChatGifLink.extractingFirst(from: parsed.text) {
            return MessageDisplayContent(text: gif.text, stickers: parsed.stickers,
                                         unavailableStickerCount: parsed.unavailableTokens.count,
                                         inline: .image(gif.url))
        }
        return MessageDisplayContent(
            text: parsed.text, stickers: parsed.stickers,
            unavailableStickerCount: parsed.unavailableTokens.count,
            inline: MessageInlineContent.detect(in: parsed.text, inlineMedia: inlineMedia, linkPreviews: linkPreviews))
    }

    var hasGIF: Bool {
        if case .image(let url) = inline { return ChatGifLink.isGIF(url) }
        return false
    }
}

struct MessageInlineContentView: View {
    let content: MessageInlineContent
    @State private var viewing: MessageLinkTarget?
    @State private var imageAttempt = 0

    var body: some View {
        switch content {
        case .image(let url) where ChatGifLink.isGIF(url):
            MessageInlineGifView(url: url)
        case .image(let url):
            ModulaRemoteImage(url: url, cacheKey: "message-inline:\(url.absoluteString)", maximumPixelSize: 900, retryID: imageAttempt) { phase in
                switch phase {
                case .success(let image):
                    // Roadmap #05: tap opens the full-screen viewer (pinch / double-tap zoom).
                    Button {
                        HapticEngine.shared.play(.navigation)
                        viewing = MessageLinkTarget(url: url)
                    } label: {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                            .frame(maxWidth: 240, maxHeight: 240)
                            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Image from \(url.host() ?? "link")")
                    .accessibilityHint("Opens full screen")
                    .accessibilityIdentifier("messages.inlineImage")
                    .fullScreenCover(item: $viewing) { target in
                        MessageImageViewer(url: target.url, preview: image)
                    }
                case .failure:
                    // An honest failure with a way back (B7): loading
                    // and failure used to share this one placeholder,
                    // so a failed image sat as a blank box forever.
                    Button {
                        imageAttempt += 1
                    } label: {
                        VStack(spacing: 6) {
                            Image(systemName: "photo.badge.exclamationmark")
                                .font(.title3)
                            Text("Image couldn't load")
                                .font(.caption.weight(.semibold))
                            Text("Tap to try again")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        .foregroundStyle(.primary)
                        .frame(width: 180, height: 120)
                        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.primary.opacity(0.06)))
                        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Image couldn't load")
                    .accessibilityHint("Tap to try again")
                    .accessibilityIdentifier("messages.inlineImage.failed")
                case .loading:
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(Color.primary.opacity(0.06))
                        .frame(width: 180, height: 120)
                        .overlay { Image(systemName: "photo").foregroundStyle(.secondary) }
                        .accessibilityHidden(true)
                }
            }
        case .video(let url):
            MessageInlineVideoTile(url: url)
        case .link(let url):
            MessageLinkPreview(url: url)
                .frame(maxWidth: 280)
        }
    }
}

/// A GIF in a chat bubble, inline or attached. The tile takes the
/// decoded GIF's own shape inside chat bounds, so a portrait GIF is
/// never cropped into a landscape box; tapping it opens the whole
/// thing full screen, still animated. A load or decode that fails
/// says so and gives the shortened link back, because the address
/// has already been taken out of the words.
struct MessageInlineGifView: View {
    let url: URL
    @State private var viewing: MessageLinkTarget?
    @State private var phase: ModulaAnimatedImagePhase = .loading
    @State private var attempt = 0
    @Environment(AppEnvironment.self) private var app

    static let maxWidth: CGFloat = 240
    static let maxHeight: CGFloat = 300

    /// How long a chat GIF gets to arrive before the tile stops
    /// spinning and says it failed, with a retry (B7: the tile could
    /// sit on its spinner forever when a load stalled). The load
    /// itself keeps running past the deadline and warms the cache,
    /// so a retry after a stall usually lands instantly.
    static let loadDeadline: Duration = .seconds(15)

    /// The decoded size fitted inside the chat bounds, aspect kept.
    /// An unknown or empty size gets the old landscape placeholder.
    nonisolated static func tileSize(for imageSize: CGSize) -> CGSize {
        guard imageSize.width > 0, imageSize.height > 0 else { return CGSize(width: 240, height: 180) }
        let scale = min(maxWidth / imageSize.width, maxHeight / imageSize.height)
        return CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
    }

    var body: some View {
        Group {
            switch phase {
            case .loading:
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color.primary.opacity(0.06))
                    .frame(width: 240, height: 180)
                    .overlay { ProgressView() }
                    .accessibilityLabel("GIF loading")
                    .accessibilityIdentifier("messages.inlineGif.loading")
            case .success(let image):
                let size = Self.tileSize(for: image.size)
                Button {
                    HapticEngine.shared.play(.navigation)
                    viewing = MessageLinkTarget(url: url)
                } label: {
                    ZStack(alignment: .bottomLeading) {
                        ModulaAnimatedImage(image: image, contentMode: .scaleAspectFit)
                        Text("GIF").font(.caption2.weight(.heavy)).padding(.horizontal, 5).padding(.vertical, 2)
                            .background(.black.opacity(0.55), in: Capsule()).foregroundStyle(.white)
                            .padding(6)
                    }
                    .frame(width: size.width, height: size.height)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("GIF")
                .accessibilityHint("Opens full screen")
                .accessibilityIdentifier("messages.inlineGif")
            case .failure:
                VStack(alignment: .leading, spacing: 6) {
                    Label("GIF couldn't load", systemImage: "photo.badge.exclamationmark")
                        .font(.subheadline.weight(.semibold))
                    Link(destination: url) {
                        Text(MessagePreviewText.displayLink(url))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Button {
                        attempt += 1
                    } label: {
                        Label("Try again", systemImage: "arrow.clockwise")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("messages.inlineGif.retry")
                }
                .padding(.horizontal, 12).padding(.vertical, 10)
                .frame(maxWidth: 240, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.primary.opacity(0.06)))
                .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .accessibilityIdentifier("messages.inlineGif.failed")
            }
        }
        .task(id: attempt) { await load() }
        .fullScreenCover(item: $viewing) { target in
            MessageGifViewer(url: target.url)
        }
    }

    /// Cache first, then the shared load raced against the deadline —
    /// the same real-deadline pattern the thread loader uses, so a
    /// stalled connection becomes a visible failure, never a spinner
    /// without end.
    private func load() async {
        if let cached = ModulaAnimatedImageCache.shared.image(for: url) {
            phase = .success(cached)
            return
        }
        phase = .loading
        let thisAttempt = attempt
        var loaded: UIImage?
        let finished = await ModulaMainActorDeadline.run(after: Self.loadDeadline, onDeadline: {}) {
            loaded = await ModulaAnimatedImageCache.shared.load(url, client: app.client)
        }
        // A retry supersedes this load; its landing is not this one's.
        guard thisAttempt == attempt else { return }
        if finished, let loaded {
            phase = .success(loaded)
        } else {
            phase = .failure
        }
    }
}

/// Full-screen GIF viewer: the whole animation, fitted, never a
/// cropped still. The decoded image comes from the same cache as the
/// tile, so opening it fetches nothing again.
struct MessageGifViewer: View {
    let url: URL
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            ModulaAnimatedRemoteImagePhase(url: url) { phase in
                switch phase {
                case .loading:
                    ProgressView().tint(.white)
                case .success(let image):
                    ModulaAnimatedImage(image: image, contentMode: .scaleAspectFit)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .accessibilityLabel("GIF")
                        .accessibilityAddTraits(.isImage)
                case .failure:
                    VStack(spacing: 6) {
                        Image(systemName: "photo.badge.exclamationmark")
                            .font(.title2)
                        Text("GIF couldn't load")
                            .font(.subheadline.weight(.semibold))
                        Text(MessagePreviewText.displayLink(url))
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.7))
                            .lineLimit(1)
                    }
                    .foregroundStyle(.white)
                    .padding(20)
                }
            }
        }
        .overlay(alignment: .topTrailing) {
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.body.weight(.bold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(.black.opacity(0.45), in: Circle())
            }
            .padding(.trailing, 16)
            .padding(.top, 8)
            .accessibilityLabel("Close GIF")
            .accessibilityIdentifier("messages.gifViewer.close")
        }
        .statusBarHidden()
        .accessibilityIdentifier("messages.gifViewer")
    }
}

/// A video link in a chat: a poster frame (grabbed off the main thread, skipped in Data saver) with a glass play
/// button. Tapping plays it full screen in the system player (scrubbing, PiP and AirPlay come with it).
struct MessageInlineVideoTile: View {
    let url: URL
    /// Known length (video attachments carry it); shown as a glass badge.
    var durationMs: Int? = nil
    /// width / height when the server sent dimensions, so portrait clips aren't letterboxed into a landscape tile.
    var aspect: CGFloat? = nil
    @State private var poster: UIImage?
    @State private var playing: MessageLinkTarget?

    /// Posters are small and reused as the thread scrolls; NSCache is thread-safe and drops under memory pressure.
    nonisolated(unsafe) private static let posters: NSCache<NSURL, UIImage> = {
        let cache = NSCache<NSURL, UIImage>()
        cache.countLimit = 40
        return cache
    }()

    var body: some View {
        Button {
            HapticEngine.shared.play(.navigation)
            playing = MessageLinkTarget(url: url)
        } label: {
            ZStack {
                if let poster {
                    Image(uiImage: poster).resizable().scaledToFill()
                } else {
                    Color.primary.opacity(0.06)
                }
                Image(systemName: "play.fill")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: 48, height: 48)
                    .background(.ultraThinMaterial, in: Circle())
            }
            .frame(width: Self.tileSize(aspect: aspect).width, height: Self.tileSize(aspect: aspect).height)
            .overlay(alignment: .bottomTrailing) {
                if let label = Self.durationLabel(ms: durationMs) {
                    Text(label)
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(.ultraThinMaterial, in: Capsule())
                        .padding(8)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Self.durationLabel(ms: durationMs).map { "Video, \($0)" } ?? "Video from \(url.host() ?? "link")")
        .accessibilityHint("Plays full screen")
        .accessibilityIdentifier("messages.inlineVideo")
        .task(id: url) {
            if let cached = Self.posters.object(forKey: url as NSURL) { poster = cached; return }
            guard !ModulaPreferences.dataSaver else { return }
            let image = await Self.makePoster(url)
            guard !Task.isCancelled, let image else { return }
            Self.posters.setObject(image, forKey: url as NSURL)
            poster = image
        }
        .fullScreenCover(item: $playing) { target in
            MessageInlineVideoPlayer(url: target.url)
        }
    }

    /// "0:42", "12:05", "1:02:03"; nil when unknown or zero.
    nonisolated static func durationLabel(ms: Int?) -> String? {
        guard let ms, ms > 0 else { return nil }
        let total = (ms + 500) / 1000
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }

    /// 220 wide for landscape/unknown; portrait clips are 150 wide and up to 240 tall.
    nonisolated static func tileSize(aspect: CGFloat?) -> CGSize {
        guard let aspect, aspect > 0 else { return CGSize(width: 220, height: 150) }
        if aspect >= 1 { return CGSize(width: 220, height: max(110, min(220, 220 / aspect))) }
        return CGSize(width: 150, height: min(240, 150 / aspect))
    }

    /// First frame (0.3 s in), downsampled, generated off the main actor.
    nonisolated static func makePoster(_ url: URL) async -> UIImage? {
        await Task.detached(priority: .utility) { () -> UIImage? in
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 600, height: 600)
            guard let result = try? await generator.image(at: CMTime(seconds: 0.3, preferredTimescale: 600)) else { return nil }
            return UIImage(cgImage: result.image)
        }.value
    }
}

/// Full-screen system player for a chat video link.
struct MessageInlineVideoPlayer: View {
    let url: URL
    @State private var player: AVPlayer?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()
                if let player {
                    VideoPlayer(player: player).ignoresSafeArea(edges: .bottom)
                } else {
                    ProgressView().tint(.white)
                }
            }
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbarBackground(.black, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
            }
        }
        .onAppear {
            guard player == nil else { return }
            let next = AVPlayer(url: url)
            player = next
            next.play()
        }
        .onDisappear {
            player?.pause()
            player = nil
        }
    }
}

/// Rich link card backed by LinkPresentation. Metadata is fetched once per URL and
/// cached for the session; failures fall back to a plain host row.
struct MessageLinkPreview: View {
    let url: URL
    @State private var metadata: LPLinkMetadata?
    @State private var failed = false
    @State private var hero: UIImage?
    @State private var icon: UIImage?

    var body: some View {
        Group {
            if let metadata {
                // A compact card in the app's own style (title + domain) instead of LPLinkView,
                // which truncated long addresses mid-host ("https://www.kl-cc.co…").
                Link(destination: url) {
                  VStack(alignment: .leading, spacing: 0) {
                    if let hero {
                        Image(uiImage: hero)
                            .resizable()
                            .scaledToFill()
                            .frame(maxWidth: 280, maxHeight: 140)
                            .clipped()
                            .accessibilityHidden(true)
                    }
                    HStack(alignment: .top, spacing: 10) {
                        Group {
                            if let icon {
                                Image(uiImage: icon).resizable().scaledToFit()
                                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                            } else {
                                Image(systemName: "safari").font(.title3).foregroundStyle(.secondary)
                            }
                        }
                        .frame(width: 28, height: 28)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(metadata.title?.isEmpty == false ? metadata.title! : MessagePreviewText.displayHost(url))
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                            Text(MessagePreviewText.displayHost(url))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(12)
                  }
                    .frame(maxWidth: 280, alignment: .leading)
                    // Glass card with an optional hero image (t217u #16).
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .modulaGlass(in: RoundedRectangle(cornerRadius: 18, style: .continuous), interactive: true)
                    .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Link: \(metadata.title ?? MessagePreviewText.displayHost(url))")
                .accessibilityIdentifier("messages.linkCard")
            } else {
                Link(destination: url) {
                    Label(MessagePreviewText.displayHost(url), systemImage: failed ? "link" : "globe")
                        .font(.footnote.weight(.semibold))
                        .lineLimit(1)
                        .padding(.horizontal, 12).padding(.vertical, 9)
                        .modulaGlass(in: Capsule(), interactive: false)
                }
            }
        }
        .task(id: url) {
            // Never fetch web metadata for a modula link: the card is a
            // native destination, not a page (and the page may not exist).
            guard ModulaIncomingLink.isExternalWeb(url) else { failed = true; return }
            if let cached = MessageLinkMetadataCache.shared.metadata(for: url) {
                metadata = cached
                await loadImages(cached)
                return
            }
            let provider = LPMetadataProvider()
            provider.timeout = 8
            do {
                let fetched = try await provider.startFetchingMetadata(for: url)
                MessageLinkMetadataCache.shared.store(fetched, for: url)
                metadata = fetched
                await loadImages(fetched)
            } catch {
                failed = true
            }
        }
    }

    private func loadImages(_ metadata: LPLinkMetadata) async {
        let heroProvider = metadata.imageProvider
        let iconProvider = metadata.iconProvider
        if let heroProvider { hero = await Self.image(from: heroProvider) }
        if let iconProvider, hero == nil || icon == nil { icon = await Self.image(from: iconProvider) }
    }

    private static func image(from provider: NSItemProvider) async -> UIImage? {
        guard provider.canLoadObject(ofClass: UIImage.self) else { return nil }
        return await withCheckedContinuation { cont in
            _ = provider.loadObject(ofClass: UIImage.self) { object, _ in
                cont.resume(returning: object as? UIImage)
            }
        }
    }
}

@MainActor
final class MessageLinkMetadataCache {
    static let shared = MessageLinkMetadataCache()
    private var entries: [URL: LPLinkMetadata] = [:]
    func metadata(for url: URL) -> LPLinkMetadata? { entries[url] }
    func store(_ metadata: LPLinkMetadata, for url: URL) {
        if entries.count > 64 { entries.removeAll() }
        entries[url] = metadata
    }
}

private struct LinkPreviewRepresentable: UIViewRepresentable {
    let metadata: LPLinkMetadata
    func makeUIView(context: Context) -> LPLinkView {
        let view = LPLinkView(metadata: metadata)
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return view
    }
    func updateUIView(_ uiView: LPLinkView, context: Context) {
        uiView.metadata = metadata
    }
}


// MARK: - Link inspector (roadmap #14)

/// Routes every `openURL` inside the modified view through the inspector sheet. Applied on the
/// chat and again inside Chat info (a sheet can only present from its own level).
private struct MessageLinkInspectorModifier: ViewModifier {
    @State private var target: MessageLinkTarget?
    @Environment(\.modulaChatLinkContext) private var chatContext
    func body(content: Content) -> some View {
        content
            .environment(\.openURL, OpenURLAction { url in
                var context = chatContext ?? ModulaChatLinkContext()
                context.senderName = ModulaChatLinkContext.lastSender ?? context.senderName
                ModulaChatLinkContext.lastSender = nil
                // t177u speed: a plain https link (or a Modula link) opens straight in the Modula
                // browser; only links worth a second look (http, punycode, user@host, other apps)
                // stop at the inspector first.
                // Settings → Links → "Check chat links first" shows the inspector for every link.
                // A modula link is not a website to inspect: it opens the
                // real screen (or the honest unavailable state) directly,
                // even when every chat link is set to be checked first.
                if ModulaIncomingLink.classify(url) != .external, ModulaIncomingLink.classify(url) != .reserved {
                    ModulaLinkRouter.open(url, source: nil, chat: context)
                    return .handled
                }
                if !UserDefaults.standard.bool(forKey: "settings.links.inspectChatLinks"),
                   !MessageLinkInspectorSheet.needsInspection(url) {
                    ModulaLinkRouter.open(url, source: nil, chat: context)
                    return .handled
                }
                target = MessageLinkTarget(url: url, chat: context)
                return .handled
            })
            .sheet(item: $target) { item in
                Group {
                    // Shared-sheet step 5.
                    ModulaSheet(sizing: .form) {
                        MessageLinkInspectorSheet(url: item.url, chat: item.chat)
                    }
                }
                .modulaSheetStyle()
            }
    }
}

extension View {
    func messageLinkInspector() -> some View { modifier(MessageLinkInspectorModifier()) }
}

struct MessageLinkTarget: Identifiable, Hashable {
    let url: URL
    var chat: ModulaChatLinkContext? = nil
    var id: String { url.absoluteString }
}

/// Shows the actual destination of a link from a message before anything opens. Uses only the
/// URL in the message: no remote preview fetch, no reputation score, and no claim it is safe.
struct MessageLinkInspectorSheet: View {
    let url: URL
    var chat: ModulaChatLinkContext? = nil
    @Environment(\.dismiss) private var dismiss

    /// Links that skip straight to the browser: https with a normal host, or Modula's own.
    static func needsInspection(_ url: URL) -> Bool {
        let scheme = (url.scheme ?? "").lowercased()
        if scheme == "modula" { return false }
        guard scheme == "https", let host = url.host(percentEncoded: false)?.lowercased() else { return true }
        return host.contains("xn--") || url.user != nil
    }
    @State private var copied = false
    @State private var shareItem: ShareSheetItem?

    private var host: String { url.host(percentEncoded: false) ?? url.absoluteString }
    private var scheme: String { (url.scheme ?? "").lowercased() }
    private var notes: [String] {
        var items: [String] = []
        if scheme == "http" { items.append("This address isn’t encrypted (http).") }
        if !["http", "https"].contains(scheme), !scheme.isEmpty { items.append("Opens with another app (\(scheme):).") }
        if host.lowercased().contains("xn--") { items.append("This domain uses international characters, written here in encoded form.") }
        if url.user != nil { items.append("This address contains text before an @ sign; the real site is \(host).") }
        return items
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Goes to").font(.subheadline).foregroundStyle(.secondary)
                        Text(host)
                            .font(.title2.weight(.bold))
                            .textSelection(.enabled)
                            .accessibilityIdentifier("messages.link.host")
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Full address").font(.subheadline).foregroundStyle(.secondary)
                        Text(url.absoluteString)
                            .font(.callout.monospaced())
                            .textSelection(.enabled)
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .modulaGlass(in: RoundedRectangle(cornerRadius: 14, style: .continuous), interactive: false)
                            .accessibilityIdentifier("messages.link.address")
                    }
                    ForEach(notes, id: \.self) { note in
                        Label(note, systemImage: "info.circle")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    VStack(spacing: 10) {
                        Button {
                            HapticEngine.shared.play(.navigation)
                            let target = url
                            let context = chat
                            dismiss()
                            // Web links open in the Modula browser (with the chat context) once
                            // this sheet is gone; other schemes hand off to their app.
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                                ModulaLinkRouter.open(target, source: nil, chat: context)
                            }
                        } label: {
                            Text("Open link").font(.headline).frame(maxWidth: .infinity, minHeight: 50)
                        }
                        .buttonStyle(ModulaPressStyle(scale: 0.97, haptic: nil))
                        .modulaPrimaryCTA()
                        .accessibilityIdentifier("messages.link.open")

                        HStack(spacing: 10) {
                            Button {
                                UIPasteboard.general.url = url
                                HapticEngine.shared.play(.selection)
                                copied = true
                            } label: {
                                Label(copied ? "Copied" : "Copy link", systemImage: copied ? "checkmark" : "doc.on.doc")
                                    .frame(maxWidth: .infinity, minHeight: 46)
                            }
                            .buttonStyle(ModulaPressStyle(scale: 0.97, haptic: nil))
                            .modulaGlass(in: Capsule(), interactive: true)
                            .accessibilityIdentifier("messages.link.copy")

                            Button {
                                shareItem = ShareSheetItem(.webLink(url, title: host))
                            } label: {
                                Label("Share", systemImage: "square.and.arrow.up")
                                    .frame(maxWidth: .infinity, minHeight: 46)
                            }
                            .buttonStyle(ModulaPressStyle(scale: 0.97, haptic: nil))
                            .modulaGlass(in: Capsule(), interactive: true)
                            .accessibilityIdentifier("messages.link.share")
                        }
                    }
                    .padding(.top, 4)
                }
                .padding(20)
            }
            .modulaShareSheet(item: $shareItem)
            .navigationTitle("Link")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }
}


// MARK: - Full-screen image viewer (roadmap #05)

/// Edge-to-edge viewer for an image already shown in the chat: pinch to zoom, double-tap to
/// zoom in/out, drag to pan when zoomed, swipe down or Close to return to the same place.
/// Viewing only: nothing is saved or uploaded.
struct MessageImageViewer: View {
    let url: URL
    let preview: UIImage
    @Environment(\.dismiss) private var dismiss
    /// Tempo Chat (spec decision 4): inside a tempo chat there is
    /// no save action at all — media is view-only while temporary.
    @Environment(\.modulaTempoMediaRestricted) private var tempoMediaRestricted
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var scale: CGFloat = 1
    @State private var lastScale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero
    @State private var dismissDrag: CGFloat = 0
    @State private var visibleImage: UIImage?

    private let maxScale: CGFloat = 5

    var body: some View {
        ZStack {
            Color.black
                .opacity(1 - min(abs(dismissDrag) / 400, 0.6))
                .ignoresSafeArea()
            ModulaRemoteImage(url: url, cacheKey: "message-full:\(url.absoluteString)", maximumPixelSize: 2600) { phase in
                if case .success(let full) = phase {
                    zoomable(full)
                        .onAppear { visibleImage = full }
                } else {
                    zoomable(preview)
                        .onAppear { if visibleImage == nil { visibleImage = preview } }
                }
            }
        }
        .overlay(alignment: .top) {
            HStack {
                if !tempoMediaRestricted {
                Button(action: saveVisibleImage) {
                    Image(systemName: "square.and.arrow.down")
                        .font(.body.weight(.bold))
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .background(.black.opacity(0.45), in: Circle())
                }
                .padding(.leading, 16)
                .padding(.top, 8)
                .accessibilityLabel("Save to Photos")
                .accessibilityIdentifier("messages.imageViewer.save")
                }
                Spacer()
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.body.weight(.bold))
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .background(.black.opacity(0.45), in: Circle())
                }
                .padding(.trailing, 16)
                .padding(.top, 8)
                .accessibilityLabel("Close image")
                .accessibilityIdentifier("messages.imageViewer.close")
            }
        }
                .statusBarHidden()
        .accessibilityIdentifier("messages.imageViewer")
    }

    private func zoomable(_ image: UIImage) -> some View {
        Image(uiImage: image)
            .resizable()
            .scaledToFit()
            .scaleEffect(scale)
            .offset(x: offset.width, y: offset.height + dismissDrag)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                MagnifyGesture()
                    .onChanged { value in
                        scale = min(max(lastScale * value.magnification, 1), maxScale)
                    }
                    .onEnded { _ in
                        lastScale = scale
                        if scale <= 1.01 { reset(animated: true) }
                    }
            )
            .simultaneousGesture(
                DragGesture()
                    .onChanged { value in
                        if scale > 1 {
                            offset = CGSize(width: lastOffset.width + value.translation.width,
                                            height: lastOffset.height + value.translation.height)
                        } else {
                            dismissDrag = value.translation.height
                        }
                    }
                    .onEnded { value in
                        if scale > 1 {
                            lastOffset = offset
                        } else if abs(value.translation.height) > 120 {
                            dismiss()
                        } else {
                            withAnimation(reduceMotion ? nil : .snappy) { dismissDrag = 0 }
                        }
                    }
            )
            .onTapGesture(count: 2) {
                if scale > 1 {
                    reset(animated: true)
                } else {
                    withAnimation(reduceMotion ? nil : .snappy) { scale = 2.5; lastScale = 2.5 }
                }
            }
            .accessibilityLabel("Image from \(url.host() ?? "link")")
            .accessibilityAddTraits(.isImage)
            .accessibilityAction(named: scale > 1 ? "Zoom out" : "Zoom in") {
                if scale > 1 { reset(animated: false) } else { scale = 2.5; lastScale = 2.5 }
            }
    }

    private func saveVisibleImage() {
        let image = visibleImage ?? preview
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            guard status == .authorized || status == .limited else {
                Task { @MainActor in
                    HapticEngine.shared.play(.warning)
                    ModulaToastCenter.shared.show("Allow Photos access in Settings to save", symbol: "photo.badge.exclamationmark", tone: .info)
                }
                return
            }
            PHPhotoLibrary.shared().performChanges({
                PHAssetChangeRequest.creationRequestForAsset(from: image)
            }) { success, _ in
                Task { @MainActor in
                    HapticEngine.shared.play(success ? .saveComplete : .failure)
                    ModulaToastCenter.shared.show(success ? "Saved to Photos" : "Couldn't save image",
                                                  symbol: success ? "checkmark.circle" : "exclamationmark.triangle",
                                                  tone: .info)
                }
            }
        }
    }

    private func reset(animated: Bool) {
        withAnimation(animated && !reduceMotion ? .snappy : nil) {
            scale = 1; lastScale = 1; offset = .zero; lastOffset = .zero; dismissDrag = 0
        }
    }
}


// MARK: - Quote / sticker / link text (no raw tokens on screen)

/// Messages sent while the server had no reply field carry the quote as leading "> " lines.
/// Split them off so bubbles show a quote block instead of raw markdown.
enum MessageQuoteText {
    static func split(_ text: String) -> (quote: String?, body: String) {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        var quoted: [String] = []
        var index = 0
        while index < lines.count, lines[index].trimmingCharacters(in: .whitespaces).hasPrefix(">") {
            var line = lines[index].trimmingCharacters(in: .whitespaces)
            line.removeFirst()
            if line.hasPrefix(" ") { line.removeFirst() }
            quoted.append(line)
            index += 1
        }
        guard index > 0 else { return (nil, text) }
        let body = lines[index...].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        let quote = quoted.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return (quote, body)
    }

    /// The leading quote lines exactly as written, markers and all,
    /// and everything after them. Draft and edit handling works on
    /// the body alone and puts this prefix back untouched, so a GIF
    /// address or sticker token inside someone else's quoted words
    /// can never move into the composer's strip as the sender's own.
    static func leadingQuote(in text: String) -> (quote: String, body: String)? {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        var index = 0
        while index < lines.count, lines[index].trimmingCharacters(in: .whitespaces).hasPrefix(">") {
            index += 1
        }
        guard index > 0 else { return nil }
        return (lines[..<index].joined(separator: "\n"),
                lines[index...].joined(separator: "\n"))
    }
}

/// One-line, human text for anywhere a message is summarised: inbox rows, Starred, search,
/// notifications, reply quotes. Never shows `{{sticker:…}}` tokens, `>` quote markers or a raw URL.
enum MessagePreviewText {
    static func plain(_ raw: String) -> String {
        let split = MessageQuoteText.split(raw)
        let parsed = ModulaLocalSticker.parse(split.body)
        let gif = ChatGifLink.extractingFirst(from: parsed.text)
        // Find 253a: a preview is visible text only, so hidden
        // spoiler/details content becomes its fixed placeholder here too.
        var text = ModulaRichText.plainText(gif?.text ?? parsed.text).trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty {
            var parts: [String] = []
            if gif != nil { parts.append("GIF") }
            if !parsed.stickers.isEmpty {
                parts.append(parsed.stickers.count == 1 ? "Sticker" : "\(parsed.stickers.count) stickers")
            }
            if !parsed.unavailableTokens.isEmpty {
                parts.append(parsed.unavailableTokens.count == 1
                             ? "Sticker unavailable" : "\(parsed.unavailableTokens.count) stickers unavailable")
            }
            if !parts.isEmpty { return parts.joined(separator: " · ") }
        }
        if text.isEmpty, let quote = split.quote, !quote.isEmpty {
            return "Reply: " + plain(quote)
        }
        if text.isEmpty { return split.quote != nil ? "Reply" : "" }
        if let url = MessageInlineContent.firstURL(in: text) {
            let urlText = url.absoluteString
            let stripped = text.replacingOccurrences(of: urlText, with: "").trimmingCharacters(in: .whitespacesAndNewlines)
            if stripped.isEmpty || text == urlText || text.hasPrefix(urlText) && stripped.count < 2 {
                return "🔗 " + displayHost(url)
            }
            text = text.replacingOccurrences(of: urlText, with: displayHost(url))
        }
        return text.replacingOccurrences(of: "\n", with: " ")
    }

    /// The full message in plain language for copy, share, speech and
    /// export: words, addresses and markup stay as written, visible
    /// sticker tokens become [Sticker] / [Sticker unavailable].
    static func humanText(_ raw: String) -> String {
        ModulaLocalSticker.replacingVisibleTokens(in: raw)
    }

    /// The sender's own words alone: no quote, no visible sticker
    /// token, no visible GIF address. Other links and markup stay as
    /// written, and a hidden run keeps its source, exactly as in the
    /// parsers above.
    static func words(in raw: String) -> String {
        let parsed = ModulaLocalSticker.parse(MessageQuoteText.split(raw).body)
        return ChatGifLink.removingAll(from: parsed.text).text
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// What the Translation popover is handed: the words, never a raw
    /// token or a provider address. Empty when there is nothing to
    /// translate, so the caller can leave the popover unopened.
    static func translationText(_ raw: String) -> String {
        words(in: raw)
    }

    /// What lifts off the composer on send: the words, or "GIF" when
    /// a GIF goes on its own. A provider address never flies across
    /// the screen, and stickers alone keep their old quiet send.
    static func flyInText(_ raw: String) -> String {
        let parsed = ModulaLocalSticker.parse(MessageQuoteText.split(raw).body)
        let gifs = ChatGifLink.removingAll(from: parsed.text)
        let words = gifs.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !words.isEmpty { return words }
        return gifs.count > 0 ? "GIF" : ""
    }

    /// "https://www.kl-cc.co.uk/x" → "kl-cc.co.uk".
    static func displayHost(_ url: URL) -> String {
        var host = url.host(percentEncoded: false) ?? url.absoluteString
        if host.lowercased().hasPrefix("www.") { host.removeFirst(4) }
        return host
    }

    /// Short visible form of a link inside a bubble: domain plus a trimmed path.
    static func displayLink(_ url: URL) -> String {
        let host = displayHost(url)
        var path = url.path(percentEncoded: false)
        if path == "/" { path = "" }
        let full = host + path
        return full.count <= 34 ? full : String(full.prefix(32)) + "…"
    }
}
