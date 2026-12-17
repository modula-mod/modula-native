import ImageIO
import SwiftUI
import UIKit

// MARK: - GIFs (Greenfield proxy; the provider key never reaches the app)

struct ModulaGif: Identifiable, Hashable, Sendable {
    let id: String
    var title: String?
    var url: URL
    var previewURL: URL
    var width: Int?
    var height: Int?
}

enum ModulaGifError: Error, Equatable {
    case notConfigured
    case failed(String)
}

struct GreenfieldGifRepository: Sendable {
    var client: GreenfieldClient

    func trending(offset: Int = 0) async throws -> (items: [ModulaGif], nextOffset: Int?) {
        try await load(path: "/v1/gifs/trending?limit=24&offset=\(offset)")
    }

    func search(_ query: String, offset: Int = 0) async throws -> (items: [ModulaGif], nextOffset: Int?) {
        let q = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        return try await load(path: "/v1/gifs/search?q=\(q)&limit=24&offset=\(offset)")
    }

    private func load(path: String) async throws -> (items: [ModulaGif], nextOffset: Int?) {
        do {
            let value = try await client.authenticatedJSON("GET", path: path)
            let items: [ModulaGif] = (value["items"]?.array ?? []).compactMap { item in
                guard let id = item["id"]?.string,
                      let url = item["url"]?.string.flatMap(URL.init(string:)) else { return nil }
                return ModulaGif(
                    id: id, title: item["title"]?.string, url: url,
                    previewURL: item["previewUrl"]?.string.flatMap(URL.init(string:)) ?? url,
                    width: item["width"]?.int, height: item["height"]?.int
                )
            }
            return (items, value["nextOffset"]?.int)
        } catch APIError.rejected(_, "CAPABILITY_DISABLED") {
            throw ModulaGifError.notConfigured
        } catch let error as APIError {
            throw ModulaGifError.failed(error.userFacingMessage)
        }
    }
}

// MARK: - Link previews (Greenfield unfurl, SSRF-guarded and cached server-side)

struct ModulaLinkPreviewData: Hashable, Sendable {
    var url: URL
    var canonicalURL: URL
    var domain: String
    var title: String?
    var description: String?
    var imageURL: URL?
    var siteName: String?
}

@MainActor
final class ModulaLinkPreviewStore {
    static let shared = ModulaLinkPreviewStore()
    private var cache: [URL: ModulaLinkPreviewData?] = [:]
    private var inflight: [URL: Task<ModulaLinkPreviewData?, Never>] = [:]

    func preview(for url: URL, client: GreenfieldClient) async -> ModulaLinkPreviewData? {
        await preview(for: url) {
            let encoded = url.absoluteString.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
            guard let value = try? await client.authenticatedJSON("GET", path: "/v1/link-previews?url=\(encoded)"),
                  let preview = value["preview"], preview["title"] != nil || preview["imageUrl"] != nil else { return nil }
            return ModulaLinkPreviewData(
                url: url,
                canonicalURL: preview["canonicalUrl"]?.string.flatMap(URL.init(string:)) ?? url,
                domain: preview["domain"]?.string ?? url.host ?? "",
                title: preview["title"]?.string,
                description: preview["description"]?.string,
                imageURL: preview["imageUrl"]?.string.flatMap(URL.init(string:)),
                siteName: preview["siteName"]?.string
            )
        }
    }

    /// Central guard, and the test seam: only an external web link is
    /// ever unfurled. A modula route, an unavailable modula address or
    /// a reserved flow (a reset or verification link may carry a token
    /// in its query) never reaches the fetcher, so merely appearing in
    /// a post, comment or profile cannot send its full address to the
    /// unfurl endpoint -- whatever the call site did.
    func preview(for url: URL, fetch: @escaping @MainActor () async -> ModulaLinkPreviewData?) async -> ModulaLinkPreviewData? {
        guard ModulaIncomingLink.isExternalWeb(url) else { return nil }
        if let cached = cache[url] { return cached }
        if let task = inflight[url] { return await task.value }
        let task = Task<ModulaLinkPreviewData?, Never> { await fetch() }
        inflight[url] = task
        let result = await task.value
        inflight[url] = nil
        cache[url] = result
        return result
    }
}

enum ModulaLinkDetector {
    /// Speed: post cards and comment rows call this from `body`, and each call used to build a new
    /// NSDataDetector (the expensive part) and scan the text again on every re-render. One shared,
    /// thread-safe detector plus a bounded memo of results (misses included) makes repeat renders a lookup.
    nonisolated(unsafe) static let shared = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)

    private final class Box: @unchecked Sendable {
        let url: URL?
        init(_ url: URL?) { self.url = url }
    }

    nonisolated(unsafe) private static let memo: NSCache<NSString, Box> = {
        let cache = NSCache<NSString, Box>()
        cache.countLimit = 600
        return cache
    }()

    /// First web link in free text (posts and comments).
    static func firstWebURL(in text: String) -> URL? {
        // Find 253a B1: redact here as well as at the call sites, so no
        // future caller can turn a hidden link into a card by accident.
        let text = ModulaRichText.redactingHiddenContent(in: text)
        // No dot, no link: skips the detector for most short texts.
        guard text.contains(".") || text.contains(":") else { return nil }
        let key = text as NSString
        if let hit = memo.object(forKey: key) { return hit.url }
        var found: URL?
        if let detector = shared {
            let range = NSRange(text.startIndex..., in: text)
            for match in detector.matches(in: text, range: range) {
                if let url = match.url, ["http", "https"].contains(url.scheme?.lowercased() ?? "") { found = url; break }
            }
        }
        memo.setObject(Box(found), forKey: key)
        return found
    }

    /// Every web link in free text (bounded: the first 3), for the
    /// preconnect trigger — the post body fires it for each link the text
    /// contains, not just the first (which is what the card shows). Not
    /// memoized: it runs once per appearance from a `.task`, not per render.
    static func webURLs(in text: String, limit: Int = 3) -> [URL] {
        let text = ModulaRichText.redactingHiddenContent(in: text)
        guard text.contains(".") || text.contains(":") else { return [] }
        guard let detector = shared else { return [] }
        var found: [URL] = []
        let range = NSRange(text.startIndex..., in: text)
        for match in detector.matches(in: text, range: range) {
            if let url = match.url, ["http", "https"].contains(url.scheme?.lowercased() ?? "") {
                found.append(url)
                if found.count >= limit { break }
            }
        }
        return found
    }
}

// MARK: - Animated remote image (GIFs animate; stills decode once)

@MainActor
final class ModulaAnimatedImageCache {
    static let shared = ModulaAnimatedImageCache()
    private let storage = NSCache<NSURL, UIImage>()
    /// In-flight loads, coalesced per URL: the picker grid and the composer strip
    /// used to fetch + decode the same GIF once per caller.
    private var inFlight: [URL: Task<UIImage?, Never>] = [:]
    private init() {
        // Was count-only (120): a few long GIFs could hold ~110 MB each with no
        // cost accounting. 64 MB total bounds the tier; see cost(of:) below.
        storage.countLimit = 120
        storage.totalCostLimit = 64 * 1_024 * 1_024
    }

    func image(for url: URL) -> UIImage? { storage.object(forKey: url as NSURL) }

    func load(_ url: URL, client: GreenfieldClient?) async -> UIImage? {
        if let cached = image(for: url) { return cached }
        if let existing = inFlight[url] { return await existing.value }
        let task = Task<UIImage?, Never> {
            let key = "gif:\(url.absoluteString)"
            // Disk first (survives relaunch): previously every revisit re-downloaded
            // and re-decoded the GIF from scratch. File I/O stays off the main actor.
            let diskData = await Task.detached(priority: .userInitiated) { ModulaImageDiskCache.read(key) }.value
            if let disk = diskData,
               let image = await Task.detached(priority: .userInitiated) { Self.decode(disk) }.value {
                storage.setObject(image, forKey: url as NSURL, cost: Self.cost(of: image))
                return image
            }
            let data: Data
            if let client, let fetched = try? await client.mediaData(from: url) {
                // Authenticated for Greenfield media (comment attachments); plain HTTPS elsewhere.
                data = fetched
            } else if let (fetched, _) = try? await URLSession.shared.data(from: url) {
                data = fetched
            } else {
                return nil
            }
            Task.detached(priority: .utility) { ModulaImageDiskCache.write(data, key: key) }
            let image = await Task.detached(priority: .userInitiated) { Self.decode(data) }.value
            if let image { storage.setObject(image, forKey: url as NSURL, cost: Self.cost(of: image)) }
            return image
        }
        inFlight[url] = task
        let image = await task.value
        inFlight[url] = nil
        return image
    }

    /// Decoded bytes held by one animated image, for the cache cost limit.
    private static func cost(of image: UIImage) -> Int {
        let frames = max(image.images?.count ?? 1, 1)
        let size = image.images?.first?.size ?? image.size
        let pixels = max(Int(size.width * image.scale) * Int(size.height * image.scale), 1)
        return min(frames * pixels * 4, Int.max)
    }

    nonisolated static func decode(_ data: Data) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return UIImage(data: data) }
        let count = CGImageSourceGetCount(source)
        guard count > 1 else { return UIImage(data: data) }
        var frames: [UIImage] = []
        var duration: Double = 0
        // Frame cap is by total pixels as well as count: 120 frames at 480 px was
        // ~110 MB of UIImages for one long GIF. 12 M pixels bounds a GIF to ~48 MB.
        var decodedPixels = 0
        let maxDecodedPixels = 12_000_000
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 480, kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary
        for index in 0..<min(count, 120) {
            guard let frame = CGImageSourceCreateThumbnailAtIndex(source, index, options) else { continue }
            decodedPixels += frame.width * frame.height
            if decodedPixels > maxDecodedPixels, !frames.isEmpty { break }
            let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
            let gif = properties?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
            let delay = (gif?[kCGImagePropertyGIFUnclampedDelayTime] as? Double) ?? (gif?[kCGImagePropertyGIFDelayTime] as? Double) ?? 0.1
            duration += max(delay, 0.02)
            frames.append(UIImage(cgImage: frame))
        }
        return UIImage.animatedImage(with: frames, duration: duration)
    }
}

private struct ModulaAnimatedImageView: UIViewRepresentable {
    let image: UIImage?
    var animates: Bool
    var contentMode: UIView.ContentMode = .scaleAspectFill

    func makeUIView(context: Context) -> UIImageView {
        let view = UIImageView()
        view.clipsToBounds = true
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        return view
    }

    func updateUIView(_ view: UIImageView, context: Context) {
        view.contentMode = contentMode
        if animates || image?.images == nil {
            view.image = image
        } else {
            view.image = image?.images?.first
        }
    }
}

/// A decoded image that animates when it has frames (paused under
/// Reduce Motion), at the caller's content mode: grids fill, a chat
/// bubble fits the whole GIF inside its bounds.
struct ModulaAnimatedImage: View {
    let image: UIImage
    var contentMode: UIView.ContentMode = .scaleAspectFill
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ModulaAnimatedImageView(image: image, animates: !reduceMotion, contentMode: contentMode)
    }
}

enum ModulaAnimatedImagePhase {
    case loading
    case success(UIImage)
    case failure
}

/// Loads one animated remote image and says how it went, for the
/// surfaces that need the decoded size or an honest failure state
/// instead of a grey box. A new URL starts again from loading, and a
/// cancelled load never lands over its replacement.
struct ModulaAnimatedRemoteImagePhase<Content: View>: View {
    let url: URL
    @ViewBuilder let content: (ModulaAnimatedImagePhase) -> Content
    @State private var phase: ModulaAnimatedImagePhase = .loading
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        content(phase)
            .task(id: url) {
                phase = .loading
                if let cached = ModulaAnimatedImageCache.shared.image(for: url) {
                    phase = .success(cached)
                    return
                }
                let image = await ModulaAnimatedImageCache.shared.load(url, client: app.client)
                guard !Task.isCancelled else { return }
                phase = image.map(ModulaAnimatedImagePhase.success) ?? .failure
            }
    }
}

/// Remote image that animates GIFs (paused under Reduce Motion).
struct ModulaAnimatedRemoteImage: View {
    let url: URL

    var body: some View {
        ModulaAnimatedRemoteImagePhase(url: url) { phase in
            ZStack {
                Color.primary.opacity(0.06)
                if case .success(let image) = phase {
                    ModulaAnimatedImage(image: image)
                }
            }
        }
    }
}
