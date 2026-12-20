import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import SwiftUI
import UniformTypeIdentifiers
import UIKit

typealias AttachmentID = String

enum AttachmentRemoteState: String, Codable, Hashable, Sendable {
    case created, uploading, uploaded, processing, ready, failed, expired, rejected

    init(parsing raw: String?) {
        self = raw.flatMap(Self.init(rawValue:)) ?? .ready
    }

    var isTerminalFailure: Bool {
        self == .failed || self == .expired || self == .rejected
    }
}

enum AttachmentKind: String, CaseIterable, Codable, Hashable, Sendable {
    case image
    case video
    case pdf
    case document
    case audio
    case unknown

    static func resolve(mimeType: String?, filename: String?, declaredKind: String? = nil) -> Self {
        let mime = mimeType?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let mime, !mime.isEmpty {
            if mime == "application/pdf" { return .pdf }
            if mime.hasPrefix("image/") { return .image }
            if mime.hasPrefix("video/") { return .video }
            if mime.hasPrefix("audio/") { return .audio }
            if documentMIMETypes.contains(mime) { return .document }
            // MIME is authoritative when supplied. Unknown MIME remains unknown rather than
            // being reclassified from an untrusted filename extension.
            return .unknown
        }

        switch declaredKind?.lowercased() {
        case "image", "photo", "media": return .image
        case "video", "movie": return .video
        case "pdf": return .pdf
        case "document", "file", "doc", "docx", "ppt", "pptx", "xls", "xlsx", "txt", "rtf", "zip": return .document
        case "audio", "music": return .audio
        default: break
        }

        guard let ext = filename.flatMap({ URL(fileURLWithPath: $0).pathExtension.lowercased() }), !ext.isEmpty else {
            return .unknown
        }
        if ext == "pdf" { return .pdf }
        if ["jpg", "jpeg", "png", "heic", "heif", "gif", "webp"].contains(ext) { return .image }
        if ["mov", "mp4", "m4v"].contains(ext) { return .video }
        if ["m4a", "mp3", "wav", "aac", "aiff", "caf"].contains(ext) { return .audio }
        if ["doc", "docx", "ppt", "pptx", "xls", "xlsx", "txt", "md", "markdown", "rtf", "zip", "json"].contains(ext) { return .document }
        return .unknown
    }

    var defaultSystemImage: String {
        switch self {
        case .image: "photo"
        case .video: "video"
        case .pdf: "doc.richtext"
        case .document: "doc"
        case .audio: "waveform"
        case .unknown: "questionmark.square.dashed"
        }
    }

    private static let documentMIMETypes: Set<String> = [
        "application/msword",
        "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
        "application/vnd.ms-powerpoint",
        "application/vnd.openxmlformats-officedocument.presentationml.presentation",
        "application/vnd.ms-excel",
        "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
        "application/rtf",
        "application/zip",
        "text/plain",
        "text/rtf",
        "text/markdown",
        "application/json"
    ]
}

struct AttachmentMetadata: Codable, Hashable, Sendable {
    var title: String?
    var creator: String?
    var pageCount: Int?
    var documentID: String?
    var location: String?
    var artworkURL: URL?
    var waveform: [Double]?
    var linkDescription: String?
    var domain: String?
    var faviconURL: URL?
    /// Development/catalog fallback only. Backend mapping never sets this field.
    var previewSystemImage: String?

    static let empty = AttachmentMetadata()
}

struct ModulaAttachment: Identifiable, Codable, Hashable, Sendable {
    let id: AttachmentID
    let kind: AttachmentKind
    let remoteURL: URL?
    let previewURL: URL?
    let thumbnailURL: URL?
    let localFileURL: URL?
    let mimeType: String?
    let filename: String?
    let byteSize: Int64?
    let dimensions: CGSize?
    let duration: TimeInterval?
    let accessibilityDescription: String?
    let metadata: AttachmentMetadata
    let remoteState: AttachmentRemoteState?

    init(
        id: AttachmentID,
        kind: AttachmentKind,
        remoteURL: URL?,
        previewURL: URL? = nil,
        thumbnailURL: URL? = nil,
        localFileURL: URL? = nil,
        mimeType: String? = nil,
        filename: String? = nil,
        byteSize: Int64? = nil,
        dimensions: CGSize? = nil,
        duration: TimeInterval? = nil,
        accessibilityDescription: String? = nil,
        metadata: AttachmentMetadata = .empty,
        remoteState: AttachmentRemoteState? = nil
    ) {
        self.id = id
        self.kind = kind
        self.remoteURL = remoteURL
        self.previewURL = previewURL
        self.thumbnailURL = thumbnailURL
        self.localFileURL = localFileURL
        self.mimeType = mimeType
        self.filename = filename
        self.byteSize = byteSize
        self.dimensions = dimensions.flatMap { $0.width > 0 && $0.height > 0 ? $0 : nil }
        self.duration = duration.flatMap { $0 >= 0 ? $0 : nil }
        self.accessibilityDescription = Self.clean(accessibilityDescription)
        self.metadata = metadata
        self.remoteState = remoteState
    }

    var displayName: String {
        Self.clean(filename) ?? Self.clean(metadata.title) ?? kind.rawValue.capitalized
    }

    var bestPreviewURL: URL? { thumbnailURL ?? previewURL }
    var playableURL: URL? { localFileURL ?? remoteURL }
    var isAvailable: Bool { localFileURL != nil || remoteURL != nil || bestPreviewURL != nil }
    var resolvedRemoteState: AttachmentRemoteState { remoteState ?? .ready }
    var cacheIdentity: String { "\(id):\(kind.rawValue)" }

    var accessibilityLabel: String {
        var values: [String] = []
        if let accessibilityDescription { values.append(accessibilityDescription) }
        values.append(kind == .pdf ? "PDF document" : kind.rawValue.capitalized)
        // A video's filename is not its name, spoken any more than shown.
        if kind != .video { values.append(displayName) }
        if let pages = metadata.pageCount, pages > 0 { values.append(pages == 1 ? "1 page" : "\(pages) pages") }
        if let byteSize, byteSize > 0 { values.append(ByteCountFormatter.string(fromByteCount: byteSize, countStyle: .file)) }
        if let duration, duration > 0 { values.append(Self.durationLabel(duration)) }
        return values.reduce(into: [String]()) { result, value in
            if !result.contains(value) { result.append(value) }
        }.joined(separator: ", ")
    }

    var uniformType: UTType? {
        if let mimeType, let type = UTType(mimeType: mimeType) { return type }
        if let filename { return UTType(filenameExtension: URL(fileURLWithPath: filename).pathExtension) }
        return nil
    }

    private static func clean(_ value: String?) -> String? {
        guard let value else { return nil }
        let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return clean.isEmpty ? nil : String(clean.prefix(240))
    }

    private static func durationLabel(_ value: TimeInterval) -> String {
        ModulaVideoPlayerLogic.clock(value)
    }
}

enum AttachmentLoadState: Equatable, Sendable {
    case loading
    case loaded
    case failed(message: String)
    case retrying
    case offlineCached
    case offlineUnavailable
}

enum ModulaRemoteImagePhase {
    case loading
    case success(UIImage)
    case failure(String)
}

enum ModulaRemoteImageDecoder {
    /// Decodes frame 0 only, so animated GIFs render as a still image on this path.
    /// That is the current behaviour for chat GIFs (see MessageInlineContent): the
    /// animated rendering lives in `ModulaAnimatedRemoteImage` (ComposerServices).
    /// Deliberately not changed here — swapping chat GIFs to the animated view is
    /// a behaviour change for the chat surface, not a perf fix.
    nonisolated static func downsample(data: Data, maximumPixelSize: CGFloat) -> UIImage? {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, options) else { return nil }
        let thumbnailOptions = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: max(64, Int(maximumPixelSize))
        ] as CFDictionary
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnailOptions) else { return nil }
        return UIImage(cgImage: cgImage)
    }
}

/// Authenticated, downsampled image loading for Greenfield media. Cache identity is
/// supplied by the attachment/profile domain rather than a temporary access URL.
struct ModulaRemoteImage<Content: View>: View {
    let url: URL?
    let cacheKey: String
    var maximumPixelSize: CGFloat = 1_600
    var retryID = 0
    let content: (ModulaRemoteImagePhase) -> Content

    @Environment(AppEnvironment.self) private var app
    @State private var phase: ModulaRemoteImagePhase

    init(
        url: URL?,
        cacheKey: String,
        maximumPixelSize: CGFloat = 1_600,
        retryID: Int = 0,
        @ViewBuilder content: @escaping (ModulaRemoteImagePhase) -> Content
    ) {
        self.url = url
        self.cacheKey = cacheKey
        self.maximumPixelSize = maximumPixelSize
        self.retryID = retryID
        self.content = content
        // Seed from the memory cache so re-appearing cells render instantly (no loading flash).
        let cached = MainActor.assumeIsolated { ModulaRemoteImageCache.shared.image(for: cacheKey, atLeast: maximumPixelSize) }
        _phase = State(initialValue: cached.map { .success($0) } ?? .loading)
    }

    private var showsRealImage: Bool {
        if case .success = phase { return true }
        return false
    }

    var body: some View {
        content(phase)
            // Find 545: Smart Invert must not recolour real media.
            // Only a decoded image opts out — loading and failure
            // states are chrome and text, and invert like the rest
            // of the screen. Classic Invert still inverts all, by
            // the system's design.
            .accessibilityIgnoresInvertColors(showsRealImage)
            .task(id: TaskIdentity(cacheKey: cacheKey, url: url, retryID: retryID)) {
                await load()
            }
    }

    @MainActor
    private func load() async {
        guard let url else {
            phase = .failure("Media is unavailable.")
            return
        }
        if let cached = ModulaRemoteImageCache.shared.image(for: cacheKey, atLeast: maximumPixelSize) {
            phase = .success(cached)
            return
        }
        phase = .loading
        do {
            let client = app.client
            // A local file (a staged chat photo, a decrypted attachment)
            // is read and decoded directly: the authenticated pipeline
            // is HTTPS-only, and its disk cache must never hold
            // decrypted plaintext. Pixels only, in memory, for this view.
            if url.isFileURL {
                // Read AND downsample off the main actor (2026-12-16
                // freeze): the decode used to run synchronously here,
                // so a large staged or decrypted photo hitched the
                // chat on open. Still no cache of any kind — pixels
                // only, in memory, for this view.
                let maximumPixelSize = maximumPixelSize
                let image = try await Task.detached(priority: .userInitiated) { () -> UIImage? in
                    ModulaRemoteImageDecoder.downsample(data: try Data(contentsOf: url),
                                                        maximumPixelSize: maximumPixelSize)
                }.value
                try Task.checkCancellation()
                guard let image else {
                    phase = .failure("The image could not be decoded.")
                    return
                }
                phase = .success(image)
                return
            }
            let data = try await ModulaRemoteImagePipeline.shared.data(for: cacheKey) {
                try await client.mediaData(from: url)
            }
            try Task.checkCancellation()
            guard let image = await ModulaImageDecodeGate.shared.decode(key: cacheKey, data: data, maximumPixelSize: maximumPixelSize, priority: .userInitiated) else {
                phase = .failure("The image could not be decoded.")
                return
            }
            ModulaRemoteImageCache.shared.insert(image, for: cacheKey, requestedPixelSize: maximumPixelSize)
            phase = .success(image)
        } catch is CancellationError {
            return
        } catch {
            phase = .failure("The image could not be loaded.")
        }
    }

    private struct TaskIdentity: Hashable {
        let cacheKey: String
        let url: URL?
        let retryID: Int
    }
}

/// Warms the shared image cache for content that is about to scroll on screen.
enum ModulaImagePrefetcher {
    @MainActor private static var requested = Set<String>()
    @MainActor private static var inFlight = 0

    /// Round 11 speed: how many prefetches may run at once. Fast scrolls used to queue dozens,
    /// all competing with the images actually on screen; metered links / Low Power get fewer and
    /// Data Saver on a metered link gets none (on-screen images still load).
    nonisolated static func budget(dataSaver: Bool, expensive: Bool, lowPower: Bool, preload: Bool = true,
                                   thermal: ProcessInfo.ThermalState = .nominal) -> Int {
        // Find 421: the preload switch governed video and stories but
        // never image prefetch, so "off" still warmed the image cache.
        if !preload { return 0 }
        if dataSaver && expensive { return 0 }
        // Find 546, speculative rung only: a hot phone sheds image
        // prefetch before the system throttles the whole app. Fair
        // narrows it, serious and critical stop it; on-screen images
        // always load, and nothing the person asked for is delayed.
        // No ambient-animation or autoplay rung is claimed here.
        if thermal == .serious || thermal == .critical { return 0 }
        if expensive || lowPower || thermal == .fair { return 2 }
        return 6
    }

    @MainActor static func forgetRequested() { requested.removeAll(keepingCapacity: false) }

    @MainActor static func prefetch(url: URL?, cacheKey: String, maximumPixelSize: CGFloat, client: GreenfieldClient) {
        guard let url, !requested.contains(cacheKey),
              ModulaRemoteImageCache.shared.image(for: cacheKey, atLeast: maximumPixelSize) == nil else { return }
        let limit = budget(dataSaver: ModulaPreferences.dataSaver,
                           expensive: NetworkConditions.shared.isExpensive,
                           lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled,
                           preload: ModulaPreferences.preloadMedia,
                           thermal: ProcessInfo.processInfo.thermalState)
        // Over budget: skip without marking it requested, so a later pass can still fetch it.
        guard inFlight < limit else { return }
        requested.insert(cacheKey)
        if requested.count > 600 { requested.removeAll(keepingCapacity: true) }
        inFlight += 1
        Task(priority: .utility) { @MainActor in
            defer { inFlight -= 1 }
            guard let data = try? await ModulaRemoteImagePipeline.shared.data(for: cacheKey, fetch: { try await client.mediaData(from: url) }) else {
                // A failed prefetch (offline, timeout) may be retried next time it comes up.
                requested.remove(cacheKey)
                return
            }
            guard let image = await ModulaImageDecodeGate.shared.decode(key: cacheKey, data: data, maximumPixelSize: maximumPixelSize, priority: .utility) else { return }
            ModulaRemoteImageCache.shared.insert(image, for: cacheKey, requestedPixelSize: maximumPixelSize)
        }
    }
}

/// Speed: one decode per key+size at a time. A prefetch and the on-screen cell (or two cells
/// showing the same avatar) used to decode the same bytes in parallel during fast scrolls.
private actor ModulaImageDecodeGate {
    static let shared = ModulaImageDecodeGate()
    private var inFlight: [String: Task<UIImage?, Never>] = [:]

    func decode(key: String, data: Data, maximumPixelSize: CGFloat, priority: TaskPriority) async -> UIImage? {
        let slot = "\(key)|\(Int(maximumPixelSize))"
        if let existing = inFlight[slot] {
            ModulaSignpost.event("ImageDecodeCoalesced", slot)
            return await existing.value
        }
        let task = Task.detached(priority: priority) { () -> UIImage? in
            ModulaSignpost.measure("ImageDecode", "\(Int(maximumPixelSize))px") {
                ModulaRemoteImageDecoder.downsample(data: data, maximumPixelSize: maximumPixelSize)
            }
        }
        inFlight[slot] = task
        let image = await task.value
        inFlight[slot] = nil
        return image
    }
}

private actor ModulaRemoteImagePipeline {
    static let shared = ModulaRemoteImagePipeline()
    private var inFlight: [String: Task<Data, Error>] = [:]

    func data(for key: String, fetch: @escaping @Sendable () async throws -> Data) async throws -> Data {
        if let existing = inFlight[key] { return try await existing.value }
        // Disk first (survives relaunch), network second; file IO stays off the actor.
        let task = Task.detached(priority: .userInitiated) { () async throws -> Data in
            if let disk = ModulaImageDiskCache.read(key) { return disk }
            let data = try await fetch()
            ModulaImageDiskCache.write(data, key: key)
            return data
        }
        inFlight[key] = task
        do {
            let data = try await task.value
            inFlight[key] = nil
            return data
        } catch {
            inFlight[key] = nil
            throw error
        }
    }
}

@MainActor
final class ModulaRemoteImageCache {
    static let shared = ModulaRemoteImageCache()
    private let storage = NSCache<NSString, UIImage>()

    private var observers: [NSObjectProtocol] = []

    private init() {
        // Round 12 memory: limits scale with the device instead of a flat 160 + 40 MB, which was
        // over a fifth of what a 3 GB phone gives a foreground app before jetsam.
        let limits = Self.limits(physicalMemory: ProcessInfo.processInfo.physicalMemory)
        storage.countLimit = 260
        storage.totalCostLimit = limits.large
        small.totalCostLimit = limits.small
        let center = NotificationCenter.default
        // Memory warning: drop the large tier (feed photos re-decode from the disk cache, no network)
        // and keep the small one (avatars), which is cheap and on nearly every screen.
        observers.append(center.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { ModulaRemoteImageCache.shared.purge(keepSmall: true) }
        })
        // Background: release the large tier so a suspended Modula is a smaller jetsam target and
        // is still there when you come back. Avatars stay so the first frame back isn't blank.
        observers.append(center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { ModulaRemoteImageCache.shared.purge(keepSmall: true) }
        })
    }

    /// Decoded-image budgets (bytes) for the large and small tiers, from physical memory.
    /// ≤2 GB: 48 + 16 MB, ≤4 GB: 96 + 32 MB, ≤6 GB: 140 + 40 MB, above: 180 + 48 MB.
    nonisolated static func limits(physicalMemory: UInt64) -> (large: Int, small: Int) {
        let gb: UInt64 = 1_024 * 1_024 * 1_024
        let mb = 1_024 * 1_024
        switch physicalMemory {
        case ..<(2 * gb + gb / 2): return (48 * mb, 16 * mb)
        case ..<(4 * gb + gb / 2): return (96 * mb, 32 * mb)
        case ..<(6 * gb + gb / 2): return (140 * mb, 40 * mb)
        default: return (180 * mb, 48 * mb)
        }
    }

    func purge(keepSmall: Bool) {
        storage.removeAllObjects()
        // A full purge (sign-out / account switch) also drops the small and viewer
        // tiers: nothing decoded for the previous account may survive it. The
        // memory-warning / background purges pass `keepSmall: true` and are unchanged.
        if !keepSmall {
            small.removeAllObjects()
            viewer.removeAllObjects()
        }
        complete.removeAll(keepingCapacity: false)
        // Purged keys must be prefetchable again, or they'd only load once they're on screen.
        ModulaImagePrefetcher.forgetRequested()
    }

    /// Avatars / story-tray rings / icons: tiny, reused everywhere, and previously
    /// evicted whenever a few large feed photos filled the shared cache.
    private let small: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 600
        cache.totalCostLimit = 40 * 1_024 * 1_024
        return cache
    }()

    /// Full-screen viewer decodes (`viewer:` keys): previously a single 4096 px
    /// photo (~67 MB) sat in the shared tier and evicted the whole feed cache.
    /// The viewer gets its own small tier so it can only evict itself.
    private let viewer: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 12
        cache.totalCostLimit = 48 * 1_024 * 1_024
        return cache
    }()

    /// Keys whose cached decode is the full original (the source was smaller than the request).
    private var complete = Set<String>()

    /// Bug fix: one cache key can be shown at several sizes (avatar → profile header, feed → viewer).
    /// A small decode used to be returned for a large request and upscaled (blurry). Now a cached
    /// image only satisfies requests it can render sharply; otherwise the caller re-decodes from the
    /// disk cache (no network) and replaces the entry.
    func image(for key: String, atLeast pixelSize: CGFloat = 0) -> UIImage? {
        guard let image = viewer.object(forKey: key as NSString) ?? small.object(forKey: key as NSString) ?? storage.object(forKey: key as NSString) else { return nil }
        guard pixelSize > 0, !complete.contains(key) else { return image }
        let longest = max(image.size.width, image.size.height) * image.scale
        return longest >= pixelSize * 0.85 ? image : nil
    }

    func insert(_ image: UIImage, for key: String, requestedPixelSize: CGFloat = 0) {
        let width = image.size.width * image.scale, height = image.size.height * image.scale
        if requestedPixelSize > 0, max(width, height) < requestedPixelSize - 1 { complete.insert(key) } else { complete.remove(key) }
        if complete.count > 4_000 { complete.removeAll(keepingCapacity: true) }
        let cost = min(Int(width * height) * 4, Int.max)
        // One entry per key: a sharper re-decode must not be shadowed by the old one in the other tier.
        if key.hasPrefix("viewer:") {
            small.removeObject(forKey: key as NSString)
            storage.removeObject(forKey: key as NSString)
            viewer.setObject(image, forKey: key as NSString, cost: cost)
        } else if max(width, height) <= 480 {
            viewer.removeObject(forKey: key as NSString)
            storage.removeObject(forKey: key as NSString)
            small.setObject(image, forKey: key as NSString, cost: cost)
        } else {
            viewer.removeObject(forKey: key as NSString)
            small.removeObject(forKey: key as NSString)
            storage.setObject(image, forKey: key as NSString, cost: cost)
        }
    }
}


/// Feed images are decoded at this longest side (a full-width card on the largest
/// iPhone is ~1320 px wide); 2000 px decoded 56% more pixels for no visible gain.
enum ModulaFeedImage {
    static let maxPixels: CGFloat = 1_600
}

/// Encoded image bytes on disk (Caches/modula-images), keyed by the stable media
/// cache key, so relaunches and re-visits don't re-download. Trimmed to ~250 MB
/// after launch, cleared from Settings → Storage and on sign-out.
enum ModulaImageDiskCache {
    nonisolated private static let hexDigits: [UInt8] = Array("0123456789abcdef".utf8)

    nonisolated static var root: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("modula-images", isDirectory: true)
    }

    nonisolated private static func file(for key: String) -> URL {
        // Speed: table hex instead of 32 `String(format:)` calls per lookup (runs for every image load).
        let digest = SHA256.hash(data: Data(key.utf8))
        var chars = [UInt8](); chars.reserveCapacity(40)
        for byte in digest.prefix(20) {
            chars.append(hexDigits[Int(byte >> 4)]); chars.append(hexDigits[Int(byte & 0x0F)])
        }
        return root.appendingPathComponent(String(decoding: chars, as: UTF8.self))
    }

    nonisolated static func read(_ key: String) -> Data? {
        let url = file(for: key)
        guard let data = try? Data(contentsOf: url), !data.isEmpty else { return nil }
        // LRU touch, at most daily: this was a filesystem write on every
        // cache hit — every avatar, every card, every scroll back — to
        // maintain an ordering the trim only reads at 250 MB.
        let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        if modified.map({ Date().timeIntervalSince($0) > 86_400 }) ?? true {
            try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
        }
        return data
    }

    nonisolated static func write(_ data: Data, key: String) {
        guard !data.isEmpty, data.count <= 12_000_000 else { return }
        let url = file(for: key)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    nonisolated static func byteCount() -> Int64 {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        return files.reduce(Int64(0)) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    }

    nonisolated static func clear() {
        try? FileManager.default.removeItem(at: root)
    }

    nonisolated static func trimInBackground(limit: Int64 = 250_000_000, target: Int64 = 180_000_000) {
        Task.detached(priority: .background) {
            let fm = FileManager.default
            let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey]
            guard let files = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: keys) else { return }
            var entries = files.map { url -> (URL, Int64, Date) in
                let values = try? url.resourceValues(forKeys: Set(keys))
                return (url, Int64(values?.fileSize ?? 0), values?.contentModificationDate ?? .distantPast)
            }
            var total = entries.reduce(Int64(0)) { $0 + $1.1 }
            guard total > limit else { return }
            entries.sort { $0.2 < $1.2 }
            for entry in entries where total > target {
                try? fm.removeItem(at: entry.0)
                total -= entry.1
            }
        }
    }
}
