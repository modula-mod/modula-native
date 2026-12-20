import Foundation
import Observation

protocol AttachmentRemoteDownloading: Sendable {
    func download(from url: URL) async throws -> URL
}

struct URLSessionAttachmentDownloader: AttachmentRemoteDownloading {
    func download(from url: URL) async throws -> URL {
        let (temporaryURL, response) = try await URLSession.shared.download(from: url)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw AttachmentDownloadError.invalidResponse
        }
        return temporaryURL
    }
}

struct GreenfieldAttachmentDownloader: AttachmentRemoteDownloading {
    let client: GreenfieldClient

    func download(from url: URL) async throws -> URL {
        try await client.downloadMedia(from: url)
    }
}

enum AttachmentDownloadError: LocalizedError, Equatable {
    case unavailable
    case invalidResponse
    case cancelled
    /// Find 421: downloads are set to Wi-Fi only and this link is metered.
    case waitingForWiFi

    var errorDescription: String? {
        switch self {
        case .unavailable: "This attachment is unavailable."
        case .invalidResponse: "The attachment could not be downloaded."
        case .cancelled: "The download was cancelled."
        case .waitingForWiFi: "Downloads are set to Wi-Fi only, and this connection is metered. Connect to Wi-Fi, or change it in Settings, Battery & Data."
        }
    }
}

enum AttachmentDownloadState: Equatable, Sendable {
    case notDownloaded
    case downloading
    case downloaded(URL)
    case failed(String)
}

actor AttachmentDownloadManager {
    static let shared = AttachmentDownloadManager()

    private let store: PrivateFileStore
    private let downloader: any AttachmentRemoteDownloading
    private var inFlight: [AttachmentID: Task<URL, Error>] = [:]

    init(
        store: PrivateFileStore = PrivateFileStore(domain: .attachmentDownloads),
        downloader: any AttachmentRemoteDownloading = URLSessionAttachmentDownloader()
    ) {
        self.store = store
        self.downloader = downloader
    }

    /// A file already on disk. When the caller knows where the
    /// attachment came from, that source is recorded with the stored
    /// copy too — opening a legacy download from its post is how it
    /// stops being unprovenanced. A local file that was never a
    /// download records nothing.
    func cachedURL(for attachment: ModulaAttachment, provenance: DownloadProvenance? = nil) -> URL? {
        if let local = attachment.localFileURL, FileManager.default.fileExists(atPath: local.path) {
            return local
        }
        let filename = cacheFilename(for: attachment)
        guard store.fileExists(filename: filename) else { return nil }
        if let provenance { record(attachment, filename: filename, provenance: provenance) }
        return store.url(filename: filename)
    }

    private func record(_ attachment: ModulaAttachment, filename: String, provenance: DownloadProvenance?) {
        DownloadedMediaIndex(store: store).record(
            filename: filename, title: attachment.filename, kind: attachment.kind.rawValue,
            mimeType: attachment.mimeType, provenance: provenance)
    }

    func download(_ attachment: ModulaAttachment, provenance: DownloadProvenance? = nil) async throws -> URL {
        if let cached = cachedURL(for: attachment, provenance: provenance) { return cached }
        guard let remoteURL = attachment.remoteURL else { throw AttachmentDownloadError.unavailable }
        // Find 421: enforced here, the one download path, after the cache
        // check -- a file already on disk never waits for a network.
        guard ModulaPreferences.downloadAllowed(
            wifiOnly: ModulaPreferences.downloadsWiFiOnly,
            expensiveNetwork: NetworkConditions.shared.isExpensive)
        else { throw AttachmentDownloadError.waitingForWiFi }
        if let existing = inFlight[attachment.id] {
            // Another surface is already fetching this file; its source
            // was recorded by that fetch, and this caller's merges in
            // fail-closed rather than being dropped.
            let saved = try await existing.value
            if let provenance { record(attachment, filename: cacheFilename(for: attachment), provenance: provenance) }
            return saved
        }

        let store = store
        let downloader = downloader
        let filename = cacheFilename(for: attachment)
        let task = Task<URL, Error> {
            try Task.checkCancellation()
            let temporaryURL = try await downloader.download(from: remoteURL)
            try Task.checkCancellation()
            let saved = try store.saveFile(at: temporaryURL, filename: filename)
            DownloadedMediaIndex(store: store).record(filename: filename, title: attachment.filename, kind: attachment.kind.rawValue, mimeType: attachment.mimeType, provenance: provenance)
            return saved
        }
        inFlight[attachment.id] = task
        defer { inFlight[attachment.id] = nil }
        do {
            return try await task.value
        } catch is CancellationError {
            throw AttachmentDownloadError.cancelled
        }
    }

    func cancel(_ attachmentID: AttachmentID) {
        inFlight[attachmentID]?.cancel()
        inFlight[attachmentID] = nil
    }

    func remove(_ attachment: ModulaAttachment) throws {
        cancel(attachment.id)
        // Through the index, so a re-download never inherits the
        // removed file's title or source.
        try DownloadedMediaIndex(store: store).remove(filename: cacheFilename(for: attachment))
    }

    func activeDownloadCount() -> Int { inFlight.count }

    /// Files saved for offline viewing, newest first (Settings → Data & Storage → Downloads).
    func listDownloads() -> [DownloadedMedia] {
        DownloadedMediaIndex(store: store).list()
    }

    func removeDownload(_ item: DownloadedMedia) throws {
        try DownloadedMediaIndex(store: store).remove(filename: item.filename)
    }

    /// Removes every downloaded file. Returns the bytes freed.
    @discardableResult
    func removeAllDownloads() throws -> Int64 {
        for task in inFlight.values { task.cancel() }
        inFlight.removeAll()
        return try DownloadedMediaIndex(store: store).removeAll()
    }

    private func cacheFilename(for attachment: ModulaAttachment) -> String {
        let ext = attachment.uniformType?.preferredFilenameExtension
            ?? attachment.remoteURL?.pathExtension.nilIfEmpty
            ?? "data"
        let safeID = attachment.id.replacingOccurrences(of: "[^A-Za-z0-9_-]", with: "_", options: .regularExpression)
        return "\(safeID).\(ext)"
    }
}

@MainActor @Observable
final class AttachmentDownloadModel {
    private(set) var state: AttachmentDownloadState = .notDownloaded
    private var task: Task<Void, Never>?
    private var manager: AttachmentDownloadManager

    init(manager: AttachmentDownloadManager = .shared) {
        self.manager = manager
    }

    /// `shareGate` is where the attachment came from, recorded with
    /// the download so Downloads re-checks the same audience. Blocked
    /// by default: a caller that establishes nothing records nothing.
    func prepare(
        _ attachment: ModulaAttachment,
        downloadsRemote: Bool,
        shareGate: ShareGate = .blocked,
        manager: AttachmentDownloadManager? = nil,
        announce: Bool = false
    ) {
        if let manager { self.manager = manager }
        let activeManager = self.manager
        task?.cancel()
        task = Task {
            let provenance = DownloadProvenance(gate: shareGate)
            if let local = await activeManager.cachedURL(for: attachment, provenance: provenance) {
                state = .downloaded(local)
                return
            }
            guard downloadsRemote else {
                state = .notDownloaded
                return
            }
            state = .downloading
            do {
                state = .downloaded(try await activeManager.download(attachment, provenance: provenance))
                // Completion only, and only for a download the person
                // asked for: there is no byte fraction, and automatic
                // rendering downloads never toast (2026-12-16).
                if announce {
                    ModulaToastCenter.shared.show("Downloaded", symbol: "arrow.down.circle.fill", tone: .success)
                }
            } catch is CancellationError {
                state = .notDownloaded
            } catch {
                state = .failed(error.localizedDescription)
                if announce {
                    ModulaToastCenter.shared.show("Download failed", symbol: "exclamationmark.triangle", tone: .error)
                }
            }
        }
    }

    func retry(
        _ attachment: ModulaAttachment,
        shareGate: ShareGate = .blocked,
        manager: AttachmentDownloadManager? = nil
    ) {
        prepare(attachment, downloadsRemote: true, shareGate: shareGate, manager: manager, announce: true)
    }

    func cancel(_ attachmentID: AttachmentID) {
        task?.cancel()
        task = nil
        Task { await manager.cancel(attachmentID) }
        state = .notDownloaded
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
