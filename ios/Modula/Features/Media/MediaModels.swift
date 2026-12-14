import CoreGraphics
import Foundation

enum MediaKind: String, Hashable, Sendable {
    case image
    case video
    case audio
    case unknown

    init(parsing raw: String?) {
        switch (raw ?? "").lowercased() {
        case "image", "photo", "jpeg", "jpg", "png", "webp", "gif": self = .image
        case "video", "mp4", "mov": self = .video
        case "audio", "music": self = .audio
        default: self = .unknown
        }
    }
}

struct MediaDimensions: Hashable, Sendable {
    var width: Int
    var height: Int

    var aspectRatio: CGFloat? {
        guard width > 0, height > 0 else { return nil }
        return CGFloat(width) / CGFloat(height)
    }
}

enum MediaPlaybackState: Hashable, Sendable {
    case idle
    /// An item is attached but AVFoundation has not said it can play yet.
    case preparing
    /// The item can play and nobody has asked it to yet (autoplay off).
    case ready
    case playing
    case paused
    /// Playback was asked for and AVFoundation is waiting for data. This is
    /// deliberately not `.playing`: a reel that has not produced a frame
    /// must never present itself as playing.
    case stalled
    case failed

    /// The one place the player's visible state is decided, kept pure so
    /// every transition is testable without AVFoundation.
    static func resolve(
        hasPlayer: Bool,
        failed: Bool,
        itemReady: Bool,
        wantsPlayback: Bool,
        isSuspended: Bool,
        hasPlaybackIntent: Bool,
        timeControlPlaying: Bool,
        waitingForData: Bool
    ) -> MediaPlaybackState {
        guard hasPlayer else { return .idle }
        if failed { return .failed }
        if isSuspended { return .paused }
        if wantsPlayback {
            if timeControlPlaying { return .playing }
            // Asked to play, item ready, but no frames are moving: buffering.
            if itemReady || waitingForData { return .stalled }
            return .preparing
        }
        if hasPlaybackIntent { return .paused }
        return itemReady ? .ready : .preparing
    }
}

/// A sanitised playback failure: the error domain and code only, never the
/// URL, its query, or any token AVFoundation may have put in `userInfo`.
struct ModulaVideoFailure: Hashable, Sendable {
    enum Kind: Hashable, Sendable { case network, media, unknown }
    let kind: Kind
    let domain: String
    let code: Int

    init(_ error: Error?) {
        guard let error else {
            kind = .unknown; domain = "none"; code = 0; return
        }
        let ns = error as NSError
        domain = ns.domain
        code = ns.code
        switch ns.domain {
        case NSURLErrorDomain: kind = .network
        case "AVFoundationErrorDomain", "CoreMediaErrorDomain": kind = .media
        default: kind = .unknown
        }
    }

    /// Safe to log or show in diagnostics: no URL, no query, no credential.
    var diagnostic: String { "\(domain)/\(code)" }

    var userMessage: String {
        switch kind {
        case .network: "The connection dropped while this video was loading."
        case .media, .unknown: "This video could not be played on this device."
        }
    }
}

/// Resolves media URLs a server payload may send relative to the API.
/// Absolute HTTPS passes through; a relative URL is accepted only as an
/// API path (`/v1/…`) on the configured HTTPS origin. Plain HTTP, file,
/// protocol-relative, credential-bearing and traversal URLs are refused
/// rather than handed to AVFoundation or an image loader. This resolver
/// only ever sees server payloads and seeds, so a `file:` URL in one is
/// never a local download: downloads enter through `localFileURL` and
/// the download state, not through payload resolution.
enum GreenfieldMediaURLResolver {
    static func resolve(_ url: URL?, baseURL: URL?) -> URL? {
        guard let url, !url.isFileURL else { return nil }
        if let scheme = url.scheme?.lowercased() {
            guard scheme == "https", url.host != nil, url.user == nil, url.password == nil else { return nil }
            return url
        }
        // Relative: no host of its own (that would be protocol-relative),
        // an absolute API path, and no traversal segment.
        guard url.host == nil, url.user == nil, url.password == nil,
              url.path.hasPrefix("/v1/"),
              !url.path.split(separator: "/").contains(".."),
              let baseURL, baseURL.scheme?.lowercased() == "https",
              baseURL.user == nil, baseURL.password == nil, let host = baseURL.host
        else { return nil }
        guard let relative = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        var components = URLComponents()
        components.scheme = "https"
        components.host = host
        components.port = baseURL.port
        components.percentEncodedPath = relative.percentEncodedPath
        components.percentEncodedQuery = relative.percentEncodedQuery
        guard let resolved = components.url, resolved.host == host else { return nil }
        return resolved
    }
}

struct MediaCacheKey: Hashable, Sendable {
    let kind: MediaKind
    let identifier: String
}

/// Shared media descriptor for profile, posts, stories, and reels.
/// Distinct DTO types should map into this instead of inventing parallel image models.
struct MediaResource: Hashable, Sendable, Identifiable {
    let id: String
    let kind: MediaKind
    let url: URL?
    let posterURL: URL?
    let altText: String?
    let dimensions: MediaDimensions?
    let duration: TimeInterval?
    let cacheKey: MediaCacheKey

    var canPlayVideo: Bool { kind == .video && url != nil }

    init(
        id: String,
        kind: MediaKind,
        url: URL?,
        posterURL: URL? = nil,
        altText: String? = nil,
        dimensions: MediaDimensions? = nil,
        duration: TimeInterval? = nil
    ) {
        self.id = id
        self.kind = kind
        self.url = url
        self.posterURL = posterURL
        self.altText = altText
        self.dimensions = dimensions
        self.duration = duration
        self.cacheKey = MediaCacheKey(kind: kind, identifier: id)
    }
}

enum MediaPayloadDecoder {
    static func resource(from value: JSONValue, fallbackID: String) -> MediaResource? {
        let id = value["id"]?.string ?? fallbackID
        let url = (value["url"]?.string ?? value["src"]?.string).flatMap(URL.init(string:))
        let poster = (value["posterUrl"]?.string ?? value["poster"]?.string ?? value["thumbnailUrl"]?.string)
            .flatMap(URL.init(string:))
        let kind = MediaKind(parsing: value["kind"]?.string ?? value["type"]?.string)
        if url == nil && poster == nil && kind == .unknown { return nil }
        let width = value["width"]?.int ?? value["dimensions"]?["width"]?.int
        let height = value["height"]?.int ?? value["dimensions"]?["height"]?.int
        let dimensions: MediaDimensions?
        if let width, let height {
            dimensions = MediaDimensions(width: width, height: height)
        } else {
            dimensions = nil
        }
        let duration = value["duration"]?.number ?? value["durationMs"]?.number.map { $0 / 1000 }
        return MediaResource(
            id: id,
            kind: kind == .unknown && url != nil ? .image : kind,
            url: url,
            posterURL: poster,
            altText: emptyToNil(value["altText"]?.string ?? value["alt"]?.string),
            dimensions: dimensions,
            duration: duration
        )
    }

    private static func emptyToNil(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
