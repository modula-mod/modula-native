@preconcurrency import AVFoundation
import Foundation
import UniformTypeIdentifiers

/// Refuses every redirect. A credential-bearing request that is answered
/// with a 3xx fails as that 3xx; it is never re-issued anywhere, so a
/// bearer cannot follow a redirect to another host.
final class RedirectRefusingDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(
        _ session: URLSession, task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

/// Who one governed video belongs to: the asset the server supplied and
/// the account-and-epoch binding that could read it. The bytes already
/// fail on an account switch, but a player also holds a title and
/// buffered frames, so the source, the mini dock and Picture in Picture
/// all carry this identity and close when it stops being current. The
/// same asset under another account — or the same account signed out
/// and back in — is a different source, never an early return onto the
/// previous session's item.
struct AuthenticatedMediaPlaybackIdentity: Equatable, Sendable {
    let assetId: String
    let account: GreenfieldClient.AccountBinding

    /// The controller's key for this source: account, epoch and asset,
    /// length-prefixed so no account id can spell another's key. Never
    /// a URL.
    var sourceKey: String {
        "governed-attachment|\(account.accountID.utf16.count):\(account.accountID)"
            + "|\(account.epoch)|\(assetId)"
    }

    func survives(_ current: GreenfieldClient.AccountBinding?) -> Bool {
        current == account
    }

    /// The teardown decision, pure: governed playback closes unless the
    /// exact account and epoch it was bound to are still current. URL
    /// playback carries no identity and is not this contract's to close.
    static func shouldClose(
        _ identity: AuthenticatedMediaPlaybackIdentity?,
        current: GreenfieldClient.AccountBinding?
    ) -> Bool {
        guard let identity else { return false }
        return !identity.survives(current)
    }
}

/// The authenticated asset source for governed record media (media v1).
///
/// AVFoundation is handed a custom-scheme URL that names only the asset id
/// the server supplied — no host, no path a package chose, and never a
/// credential. Every byte then comes through this resource-loader delegate,
/// which asks `GreenfieldClient` for bounded ranged slices of
/// `GET /v1/attachments/:id/content`: the client builds the real URL from
/// its configured origin, puts the bearer in a header to that origin only,
/// refuses redirects, refreshes once on a 401, and checks the account
/// binding on every chunk, so an account switch ends the stream.
///
/// This is the slice's one genuinely hard piece and it is deliberately
/// fail-closed rather than clever: a range the server will not answer as a
/// range, a content type AVFoundation cannot be told honestly, a cancelled
/// or superseded request, or a changed account all finish the loading
/// request with an error. There is no whole-file download fallback, no
/// on-disk or in-memory cache shared across accounts, and no second path
/// that could play the bytes some other way. It has not yet had its device
/// proof; until it does, a failure here must read as an honest playback
/// failure in the host, never as a placeholder video.
final class AuthenticatedMediaAssetSource: NSObject, AVAssetResourceLoaderDelegate,
    @unchecked Sendable {
    static let scheme = "modula-governed-media"
    /// One ranged request at a time per loading request, bounded so a
    /// "to the end of the resource" ask streams instead of downloading.
    static let chunkBytes: Int64 = 2 * 1_024 * 1_024

    private let client: GreenfieldClient
    let assetId: String
    private let binding: GreenfieldClient.AccountBinding
    /// The server DTO's own canonical values, when it had them. A probe
    /// fills in only what the DTO did not know; nothing is invented.
    private let contentTypeHint: String?
    private let sizeHint: Int64?
    private let queue = DispatchQueue(label: "digital.modula.governed-media.loader")
    private let lock = NSLock()
    private var tasks: [ObjectIdentifier: Task<Void, Never>] = [:]
    private var knownContentType: String?
    private var knownTotalLength: Int64?

    init(
        client: GreenfieldClient, assetId: String,
        binding: GreenfieldClient.AccountBinding,
        contentTypeHint: String?, sizeHint: Int?
    ) {
        self.client = client
        self.assetId = assetId
        self.binding = binding
        self.contentTypeHint = contentTypeHint
        self.sizeHint = sizeHint.flatMap { $0 > 0 ? Int64($0) : nil }
        super.init()
    }

    /// The controller's identity for this source: the asset bound to the
    /// account and epoch that could read it, never a URL.
    var identity: AuthenticatedMediaPlaybackIdentity {
        AuthenticatedMediaPlaybackIdentity(assetId: assetId, account: binding)
    }

    /// A fresh player item whose asset loads only through this delegate.
    /// The delegate is retained by the asset itself, so the item stays
    /// playable wherever the shared controller carries it — inline,
    /// fullscreen, the mini dock or Picture in Picture — without any view
    /// having to outlive it.
    func makeItem() -> AVPlayerItem {
        var components = URLComponents()
        components.scheme = Self.scheme
        components.host = "attachment"
        components.path = "/\(assetId)"
        // A UUID asset id under a fixed scheme and host always forms a URL;
        // the fallback keeps the same identity rather than trapping.
        let url = components.url ?? URL(fileURLWithPath: "/\(assetId)")
        let asset = AVURLAsset(url: url)
        asset.resourceLoader.setDelegate(self, queue: queue)
        objc_setAssociatedObject(
            asset, &Self.retainerKey, self, .OBJC_ASSOCIATION_RETAIN_NONATOMIC
        )
        let item = AVPlayerItem(
            asset: asset, automaticallyLoadedAssetKeys: [.isPlayable, .duration, .tracks]
        )
        item.preferredForwardBufferDuration = 2.5
        return item
    }

    nonisolated(unsafe) private static var retainerKey: UInt8 = 0

    // MARK: - AVAssetResourceLoaderDelegate

    func resourceLoader(
        _ resourceLoader: AVAssetResourceLoader,
        shouldWaitForLoadingOfRequestedResource loadingRequest: AVAssetResourceLoadingRequest
    ) -> Bool {
        guard let url = loadingRequest.request.url, Self.names(url, assetId: assetId) else {
            return false
        }
        let key = ObjectIdentifier(loadingRequest)
        let task = Task { [weak self] in
            guard let self else { return }
            await self.load(loadingRequest)
            self.lock.withLock { self.tasks[key] = nil }
        }
        lock.withLock { tasks[key] = task }
        return true
    }

    func resourceLoader(
        _ resourceLoader: AVAssetResourceLoader,
        didCancel loadingRequest: AVAssetResourceLoadingRequest
    ) {
        let key = ObjectIdentifier(loadingRequest)
        let task = lock.withLock { tasks.removeValue(forKey: key) }
        task?.cancel()
    }

    /// The custom URL names this asset and nothing else: fixed scheme and
    /// host, one UUID path component, no query, no fragment, no user info
    /// where a credential could hide.
    static func names(_ url: URL, assetId: String) -> Bool {
        url.scheme == scheme && url.host == "attachment"
            && url.path == "/\(assetId)" && UUID(uuidString: assetId) != nil
            && url.query == nil && url.fragment == nil
            && url.user == nil && url.password == nil && url.port == nil
    }

    // MARK: - Loading

    private func load(_ loadingRequest: AVAssetResourceLoadingRequest) async {
        do {
            if let contentInformation = loadingRequest.contentInformationRequest {
                let metadata = try await metadata()
                contentInformation.contentType = metadata.typeIdentifier
                contentInformation.contentLength = metadata.totalLength
                contentInformation.isByteRangeAccessSupported = true
            }
            if let dataRequest = loadingRequest.dataRequest {
                try await serve(dataRequest, of: loadingRequest)
            }
            guard !Task.isCancelled, !loadingRequest.isCancelled else { return }
            loadingRequest.finishLoading()
        } catch is CancellationError {
            // AVFoundation cancelled it; finishing a cancelled request is
            // its own error, so say nothing.
        } catch {
            guard !loadingRequest.isCancelled else { return }
            loadingRequest.finishLoading(with: Self.sanitised(error))
        }
    }

    private func metadata() async throws -> (typeIdentifier: String, totalLength: Int64) {
        let cached = lock.withLock { (knownContentType, knownTotalLength) }
        var contentType = cached.0 ?? contentTypeHint
        var total = cached.1 ?? sizeHint
        if contentType == nil || total == nil {
            // One byte, ranged: the answer's Content-Range and
            // Content-Type are the server's, and a server that will not
            // range fails here rather than mid-playback.
            let probe = try await client.attachmentBytes(
                id: assetId, variant: "content", range: 0...0,
                maximumBytes: 1, binding: binding
            )
            contentType = probe.contentType ?? contentType
            total = probe.totalLength ?? total
        }
        guard let contentType, let total, total > 0,
              let identifier = Self.typeIdentifier(forMIMEType: contentType)
        else { throw APIError.invalidResponse }
        lock.withLock {
            knownContentType = contentType
            knownTotalLength = total
        }
        return (identifier, total)
    }

    /// Only the video types the attachment policy accepts, told to
    /// AVFoundation as what they are. A codec AVPlayer cannot decode is
    /// then AVFoundation's honest failure, not a guess made here.
    static func typeIdentifier(forMIMEType mimeType: String) -> String? {
        switch mimeType.lowercased() {
        case "video/mp4": UTType.mpeg4Movie.identifier
        case "video/quicktime": UTType.quickTimeMovie.identifier
        default: nil
        }
    }

    private func serve(
        _ dataRequest: AVAssetResourceLoadingDataRequest,
        of loadingRequest: AVAssetResourceLoadingRequest
    ) async throws {
        let total = try await metadata().totalLength
        let start = dataRequest.requestedOffset
        guard start >= 0, start < total else { throw APIError.invalidResponse }
        let wantedEnd = dataRequest.requestsAllDataToEndOfResource
            ? total - 1
            : min(total - 1, start + Int64(dataRequest.requestedLength) - 1)
        guard wantedEnd >= start else { throw APIError.invalidResponse }
        var offset = start
        while offset <= wantedEnd {
            try Task.checkCancellation()
            guard !loadingRequest.isCancelled else { throw CancellationError() }
            let end = min(wantedEnd, offset + Self.chunkBytes - 1)
            let bytes = try await client.attachmentBytes(
                id: assetId, variant: "content", range: offset...end,
                maximumBytes: Int(Self.chunkBytes), binding: binding
            )
            guard bytes.rangeStart == offset, !bytes.data.isEmpty else {
                throw APIError.invalidResponse
            }
            dataRequest.respond(with: bytes.data)
            offset += Int64(bytes.data.count)
        }
    }

    /// Domain and code only — never a URL, an asset id or anything from an
    /// error's userInfo reaching a log or a diagnostic.
    private static func sanitised(_ error: Error) -> NSError {
        let code: Int
        switch error {
        case APIError.accountChanged: code = 1
        case APIError.rejected(let status, _): code = status
        case APIError.unauthenticated: code = 401
        default: code = 2
        }
        return NSError(domain: "digital.modula.governed-media", code: code)
    }
}
