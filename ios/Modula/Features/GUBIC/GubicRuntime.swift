import CryptoKit
import Foundation
import WebKit

/// What the GUBIC player loads. Files are always served from memory through the session scheme;
/// nothing is ever fetched from the network by the page.
struct GubicGameSource: Identifiable {
    let id: String
    let title: String
    let files: [String: Data]
    let capabilities: Set<String>
    /// True only for catalogue games: then sessions and achievements go to Greenfield.
    let serverBacked: Bool
    let localAchievements: [GubicAchievement]
    /// Find 384: the bundled game's own summary, carried with the package
    /// so the in-player reference drawer shows real, licensed content
    /// without a network round trip. Catalogue games leave this nil and
    /// the drawer reads the server detail instead; nothing is invented.
    var bundledSummary: String? = nil

    static var sample: GubicGameSource {
        GubicGameSource(id: GubicSampleGame.id, title: GubicSampleGame.title, files: GubicSampleGame.files,
                        capabilities: GubicSampleGame.capabilities, serverBacked: false,
                        localAchievements: GubicSampleGame.achievements,
                        bundledSummary: GubicSampleGame.summary)
    }
}

/// Serves one game's files from memory under `gubic://<random per play>/`.
/// That origin is stricter than the `modula-pkg://<packageId>/` name in §4.2;
/// the handler contract otherwise mirrors the spec. Unlisted paths, queries
/// and fragments fail, so the page cannot reach anything but its own package.
/// Plain Swift type (not NSObject) so it stays out of the generated ObjC header; WebKit sees `makeWebKitHandler()`.
final class GubicSchemeHandler: @unchecked Sendable {
    static let scheme = "gubic"
    // Exact §4.2 header CSP. 'self' is this play's gubic:// origin only.
    static let contentSecurityPolicy = WebGamePackageServe.headerContentSecurityPolicy
    static let resourceContentSecurityPolicy = WebGamePackageServe.headerContentSecurityPolicy

    let origin: String
    private let files: [String: Data]
    private let lock = NSLock()
    private var closed = false

    init(files: [String: Data]) {
        self.files = files
        // A fresh random origin per play keeps games (and replays) isolated from each other.
        origin = SHA256.hash(data: Data(UUID().uuidString.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    var entryURL: URL { URL(string: "\(Self.scheme)://\(origin)/index.html")! }

    func allows(_ url: URL) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard !closed, let path = WebGamePackageServe.memberPath(of: url, scheme: Self.scheme, origin: origin) else {
            return false
        }
        return files[path] != nil
    }

    func close() { lock.lock(); closed = true; lock.unlock() }

    /// Only the entry document may occupy the main frame (the bridge bootstrap
    /// is injected there). Every other main-frame target, including other
    /// listed files such as SVG or HTML, every subframe and every new window
    /// is refused.
    func allowsNavigation(to url: URL, isMainFrame: Bool) -> Bool {
        isMainFrame && url.absoluteString == entryURL.absoluteString && allows(url)
    }

    func makeWebKitHandler() -> any WKURLSchemeHandler { GubicWebKitSchemeHandler(owner: self) }

    func serve(_ task: WKURLSchemeTask) {
        lock.lock()
        let open = !closed
        lock.unlock()
        WebGamePackageServe.serve(task, scheme: Self.scheme, origin: origin, files: files, isOpen: open)
    }


}

private final class GubicWebKitSchemeHandler: NSObject, WKURLSchemeHandler {
    let owner: GubicSchemeHandler
    init(owner: GubicSchemeHandler) { self.owner = owner }
    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) { owner.serve(task) }
    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}
}

/// A message from game code, validated before anything native happens.
enum GubicBridgeMessage: Equatable {
    case ready
    case score(Int)
    case achievement(String)
    case gameOver(Int)
    case storageSet(key: String, value: String)
    case storageRemove(key: String)
    case storageClear
    /// One-time adoption of whatever the page's old WebKit localStorage
    /// still held. Native accepts it only into a namespace that has never
    /// had a save file (see GubicGameStorage), so it can never resurrect
    /// a cleared save or overwrite a newer one.
    case storageMigrate([String: String])

    static let maximumBytes = 4096
    /// Storage messages carry a save, not a score: bounded by the storage
    /// quota plus JSON overhead, never by the 4 KB control-message cap
    /// (a Voxel world alone is far larger than 4 KB).
    static let maximumStorageBytes = GubicGameStorage.maximumTotalBytes * 2 + 65_536
    static let storageCapability = "storage.namespaced"

    /// Parses `window.webkit.messageHandlers.gubic.postMessage(...)` bodies. Unknown types,
    /// undeclared capabilities, malformed keys and out-of-range numbers are dropped.
    static func parse(_ body: Any, capabilities: Set<String>) -> GubicBridgeMessage? {
        guard let object = body as? [String: Any], let type = object["type"] as? String,
              let data = try? JSONSerialization.data(withJSONObject: object) else { return nil }
        let isStorage = type.hasPrefix("storage.")
        guard data.count <= (isStorage ? maximumStorageBytes : maximumBytes) else { return nil }
        if isStorage && !capabilities.contains(storageCapability) { return nil }
        switch type {
        case "ready":
            return capabilities.contains("lifecycle") ? .ready : nil
        case "score":
            guard capabilities.contains("score"), let value = (object["value"] as? NSNumber)?.doubleValue,
                  value.isFinite, value >= 0, value <= 1_000_000_000 else { return nil }
            return .score(Int(value))
        case "achievement":
            guard capabilities.contains("achievements"), let key = object["key"] as? String,
                  key.range(of: "^[a-z0-9][a-z0-9_.-]{0,63}$", options: .regularExpression) != nil else { return nil }
            return .achievement(key)
        case "gameOver":
            guard capabilities.contains("lifecycle") else { return nil }
            let value = (object["score"] as? NSNumber)?.doubleValue ?? 0
            return .gameOver(value.isFinite ? Int(max(0, min(value, 1_000_000_000))) : 0)
        case "storage.set":
            guard let key = object["key"] as? String, let value = object["value"] as? String,
                  GubicGameStorage.isValid(key: key, value: value) else { return nil }
            return .storageSet(key: key, value: value)
        case "storage.remove":
            guard let key = object["key"] as? String, GubicGameStorage.isValid(key: key) else { return nil }
            return .storageRemove(key: key)
        case "storage.clear":
            return .storageClear
        case "storage.migrate":
            guard let entries = object["entries"] as? [String: String],
                  !entries.isEmpty, GubicGameStorage.isValid(entries: entries) else { return nil }
            return .storageMigrate(entries)
        default:
            return nil
        }
    }

    /// The frozen `window.gubic` API injected at document start in the main frame only.
    ///
    /// When `storage` is non-nil the host has given this verified game its
    /// own persistent namespace: the saved entries are seeded here, at
    /// document start, so reads are synchronous exactly like localStorage,
    /// and every write is posted back over the bridge for native to persist.
    /// The same object is exposed as `gubic.storage` and installed as
    /// `window.localStorage`, because every shipped game already saves
    /// through localStorage synchronously at boot — an async-only API would
    /// leave all of them broken until each was rewritten. The WebKit store
    /// underneath stays non-persistent: cookies and cache still die with the
    /// session, only these bounded, namespaced entries survive.
    static func bootstrapScript(hello: [String: Any], storage: [String: String]? = nil,
                                migrateLegacyStorage: Bool = false) -> String {
        let helloJSON = (try? JSONSerialization.data(withJSONObject: hello)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        let storageJSON = storage.flatMap {
            (try? JSONSerialization.data(withJSONObject: $0, options: [.sortedKeys])).flatMap { String(data: $0, encoding: .utf8) }
        } ?? "null"
        return """
        (() => {
          const post = (m) => { try { window.webkit.messageHandlers.gubic.postMessage(m); } catch (_) {} };
          const hello = Object.freeze(\(helloJSON));
          const seed = \(storageJSON);
          let storage;
          if (seed !== null) {
            const limits = {entries: \(GubicGameStorage.maximumEntries), keyBytes: \(GubicGameStorage.maximumKeyBytes),
                            valueBytes: \(GubicGameStorage.maximumValueBytes), totalBytes: \(GubicGameStorage.maximumTotalBytes)};
            const encoder = new TextEncoder();
            const bytes = (text) => encoder.encode(text).length;
            const entries = new Map(Object.entries(seed));
            const fits = (key, value) => {
              if (!key || key.includes(String.fromCharCode(0)) || bytes(key) > limits.keyBytes || bytes(value) > limits.valueBytes) return false;
              if (!entries.has(key) && entries.size >= limits.entries) return false;
              let total = bytes(key) + bytes(value);
              for (const [k, v] of entries) { if (k !== key) total += bytes(k) + bytes(v); }
              return total <= limits.totalBytes;
            };
            if (\(migrateLegacyStorage ? "true" : "false") && entries.size === 0) {
              // One-time migration: adopt what the old WebKit localStorage
              // still holds before it is shadowed. The old host used a
              // non-persistent store, so on a real phone this is normally
              // empty and nothing is invented; where a store did survive
              // (or a future host changes), the save carries over instead
              // of being stranded under a per-digest origin. Native only
              // accepts this into a namespace that never had a save file.
              try {
                const legacy = window.localStorage;
                const adopted = {};
                for (let i = 0; i < legacy.length; i++) {
                  const key = legacy.key(i);
                  const value = key === null ? null : legacy.getItem(key);
                  if (key !== null && value !== null && fits(key, value)) {
                    entries.set(key, value); adopted[key] = value;
                  }
                }
                if (Object.keys(adopted).length) post({type: 'storage.migrate', entries: adopted});
              } catch (_) {}
            }
            storage = {
              get length() { return entries.size; },
              key: (index) => { const keys = Array.from(entries.keys()); return index >= 0 && index < keys.length ? keys[index] : null; },
              getItem: (key) => { const k = String(key); return entries.has(k) ? entries.get(k) : null; },
              setItem: (key, value) => {
                const k = String(key), v = String(value);
                if (!fits(k, v)) throw new DOMException('Game storage quota exceeded', 'QuotaExceededError');
                if (entries.get(k) === v) return;
                entries.set(k, v);
                post({type: 'storage.set', key: k, value: v});
              },
              removeItem: (key) => {
                const k = String(key);
                if (entries.delete(k)) post({type: 'storage.remove', key: k});
              },
              clear: () => { if (entries.size) { entries.clear(); post({type: 'storage.clear'}); } },
            };
            try { Object.defineProperty(window, 'localStorage', {value: storage, writable: false, configurable: false}); } catch (_) {}
          }
          const api = Object.freeze({
            version: 1,
            hello,
            storage,
            ready: () => post({type: 'ready'}),
            reportScore: (value) => post({type: 'score', value: Number(value)}),
            unlockAchievement: (key) => post({type: 'achievement', key: String(key)}),
            gameOver: (detail) => post({type: 'gameOver', score: Number((detail && detail.score) || 0)}),
          });
          Object.defineProperty(window, 'gubic', {value: api, writable: false, configurable: false});
          for (const name of ['alert', 'confirm', 'prompt', 'open']) {
            try { Object.defineProperty(window, name, {value: () => undefined, writable: false, configurable: false}); } catch (_) {}
          }
          window.addEventListener('DOMContentLoaded', () => window.dispatchEvent(new CustomEvent('gubic:hello', {detail: hello})));
        })();
        """
    }
}

/// One verified game's persistent save namespace (`storage.namespaced`).
///
/// The file lives in the per-account, per-module directory, beside the
/// release slots and never inside one, so it is keyed by account and game
/// identity only: an update, a rollback or a new archive digest keeps the
/// same save (the old per-digest browser origin orphaned it on every
/// update), a different account or game can never read it, account purge
/// removes it with the rest of that account's cache, and uninstall removes
/// it with the module — which is what the games' own privacy declarations
/// promise ("removed with the game", "until uninstall").
///
/// Bounded on every axis and re-validated natively, whatever the page
/// claims. Writes are coalesced briefly and landed atomically; `flush()`
/// is called when the surface is torn down or reloaded, so a save made
/// just before exit is not left in a timer. A file that is corrupt or from
/// a newer schema fails closed: no shim is offered and the bytes are never
/// overwritten, so a downgrade cannot destroy a newer save.
final class GubicGameStorage: @unchecked Sendable {
    static let schemaVersion = 1
    static let maximumEntries = 256
    static let maximumKeyBytes = 256
    static let maximumValueBytes = 2 * 1024 * 1024
    static let maximumTotalBytes = 4 * 1024 * 1024
    static let fileName = "game-storage.json"

    private struct Envelope: Codable {
        var schemaVersion: Int
        var entries: [String: String]
    }

    let fileURL: URL
    /// False when an existing file could not be trusted. The host then
    /// offers no storage at all rather than starting over the top of it.
    let isUsable: Bool
    private let lock = NSLock()
    private var entries: [String: String]
    private var hadSaveFile: Bool
    private var dirty = false
    private var pending: DispatchWorkItem?

    init(moduleDirectory: URL) {
        fileURL = moduleDirectory.appendingPathComponent(Self.fileName)
        guard let data = try? Data(contentsOf: fileURL) else {
            entries = [:]; hadSaveFile = false; isUsable = true; return
        }
        hadSaveFile = true
        // JSON escaping can inflate the bounded entries, but not without limit.
        if data.count <= Self.maximumTotalBytes * 2 + 65_536,
           let envelope = try? JSONDecoder().decode(Envelope.self, from: data),
           envelope.schemaVersion == Self.schemaVersion,
           Self.isValid(entries: envelope.entries) {
            entries = envelope.entries; isUsable = true
        } else {
            entries = [:]; isUsable = false
        }
    }

    static func isValid(key: String) -> Bool {
        !key.isEmpty && key.utf8.count <= maximumKeyBytes && !key.contains("\0")
    }

    static func isValid(key: String, value: String) -> Bool {
        isValid(key: key) && value.utf8.count <= maximumValueBytes
    }

    static func isValid(entries: [String: String]) -> Bool {
        guard entries.count <= maximumEntries else { return false }
        var total = 0
        for (key, value) in entries {
            guard isValid(key: key, value: value) else { return false }
            total += key.utf8.count + value.utf8.count
            guard total <= maximumTotalBytes else { return false }
        }
        return true
    }

    var snapshot: [String: String] { lock.lock(); defer { lock.unlock() }; return entries }

    /// Legacy localStorage may be adopted only before this namespace has
    /// ever had a file; after any write or clear the file is the truth.
    var canMigrateLegacy: Bool { lock.lock(); defer { lock.unlock() }; return isUsable && !hadSaveFile }

    /// Applies one validated storage message. Returns false for anything
    /// that would break the quota, a late migration, or an unusable file;
    /// the in-memory truth is left exactly as it was in every such case.
    @discardableResult
    func apply(_ message: GubicBridgeMessage) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard isUsable else { return false }
        switch message {
        case .storageSet(let key, let value):
            var next = entries; next[key] = value
            guard Self.isValid(entries: next) else { return false }
            entries = next
        case .storageRemove(let key):
            entries[key] = nil
        case .storageClear:
            entries = [:]
        case .storageMigrate(let legacy):
            guard !hadSaveFile, entries.isEmpty, Self.isValid(entries: legacy) else { return false }
            entries = legacy
        case .ready, .score, .achievement, .gameOver:
            return false
        }
        // Even a clear writes an (empty) envelope: that file is what stops
        // a later legacy migration resurrecting what the player deleted.
        hadSaveFile = true
        dirty = true
        scheduleFlushLocked()
        return true
    }

    private func scheduleFlushLocked() {
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.flush() }
        pending = work
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.25, execute: work)
    }

    /// Lands any pending write now, atomically. Safe to call repeatedly.
    func flush() {
        lock.lock(); defer { lock.unlock() }
        pending?.cancel(); pending = nil
        guard isUsable, dirty else { return }
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(Envelope(schemaVersion: Self.schemaVersion, entries: entries)) else { return }
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        if (try? data.write(to: fileURL, options: [.atomic])) != nil { dirty = false }
    }
}

/// Fixed-window rate limiter per message type.
struct GubicBridgeRateLimiter {
    private var windows: [String: (start: Date, count: Int)] = [:]
    let limits: [String: Int] = ["score": 4, "achievement": 4, "ready": 2, "gameOver": 2]

    mutating func allow(_ type: String, now: Date = .now) -> Bool {
        let limit = limits[type] ?? 1
        if let window = windows[type], now.timeIntervalSince(window.start) < 1 {
            guard window.count < limit else { return false }
            windows[type] = (window.start, window.count + 1)
        } else {
            windows[type] = (now, 1)
        }
        return true
    }
}
