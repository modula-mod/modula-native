import Foundation
import CryptoKit

/// Downloaded React Native contribution host core
/// (docs/architecture/rn-host-v1.md, "Downloaded host" section).
///
/// One contribution gets its own `RCTReactNativeFactory`, and therefore
/// its own Hermes runtime, JS realm, React tree and bridge threads,
/// separate from the bundled first-party runtime and from every other
/// contribution. That is the isolation React Native 0.87 genuinely
/// offers in-process on iOS: `RCTReactNativeFactory` is an instance, its
/// delegate names one `bundleURL()`, and nothing in the installed pod
/// headers offers a process, an app extension runtime, or a memory/CPU
/// quota for a JS realm. So this is realm separation plus a network
/// prelude, never a sandbox claim: a contribution still runs in the app
/// process, can burn CPU/memory until the watchdog and circuit breaker
/// close it, and a native RN/Hermes bug is still an app bug.
///
/// Distribution is fail-closed. See `RNContributionPolicy`.

enum RNContributionPlacement: String, Equatable, Sendable {
    case module, tab, panel
}

enum RNContributionDistribution: String, Equatable, Sendable {
    /// A package in the verified cache under a `local:` release id,
    /// put there by the developer's own tooling. Debug only.
    case localDevelopment
    /// A downloaded release the server has proven first-party. No
    /// descriptor field proves that today, so nothing classifies here
    /// yet; the case exists so the gate is written before the field is.
    case firstPartyDownloaded
    /// Everything else downloaded, including "unknown".
    case thirdPartyDownloaded
}

/// The App Store gate, in code rather than in a comment.
///
/// Apple Guideline 4.7 covers HTML5/JavaScript mini apps not embedded in
/// the binary, and 4.7.2 says native platform APIs may not be extended
/// or exposed to that software without prior Apple permission; 2.5.2 and
/// the Developer Program License Agreement interpreted-code terms also
/// apply. Until Andrei holds that permission (or counsel's written
/// route) and the 4.7 obligations are built, downloaded third-party RN
/// does not run in any build, and no downloaded RN runs in a release
/// build at all. There is no remote flag, no server switch and no
/// renamed route around this: changing it is a code change in a reviewed
/// binary, which is exactly the point. Not legal advice.
enum RNContributionPolicy {
    /// Flipped only by a reviewed code change after Apple permission /
    /// counsel's written route. Never set from the network or defaults.
    static let appleDownloadedCodePermission = false

    static var isDebugBuild: Bool {
        #if DEBUG
        true
        #else
        false
        #endif
    }

    static func allows(_ distribution: RNContributionDistribution,
                       isDebug: Bool = isDebugBuild,
                       applePermission: Bool = appleDownloadedCodePermission) -> Bool {
        switch distribution {
        case .localDevelopment:
            // The developer's own package on the developer's own build.
            return isDebug
        case .firstPartyDownloaded:
            // Debug proof lane only until the store route is decided.
            return isDebug || applePermission
        case .thirdPartyDownloaded:
            return applePermission
        }
    }

    /// What a cached release provably is. The install descriptor carries
    /// no first-party provenance field today (checked against
    /// `ModuleInstallDescriptor`), so a downloaded release is never
    /// promoted on a name, a namespace or a verified-publisher flag:
    /// unknown is third-party, and third-party is refused.
    static func distribution(of release: ModuleCachedRelease) -> RNContributionDistribution {
        release.releaseId.hasPrefix("local:") ? .localDevelopment : .thirdPartyDownloaded
    }
}

/// One verified contribution bundle, prepared for exactly one factory.
struct RNContributionPackage: Equatable, Sendable {
    /// The media type a cached release must carry to be RN at all. A
    /// declarative frontend, a game archive and a JS bundle are three
    /// different things and none is ever guessed from the bytes.
    static let mediaType = "application/vnd.modula.react-native+javascript"
    /// The one bundle contract, every platform: a FULL Metro plain-JS
    /// bundle built per platform, carrying its own React and React
    /// Native JS runtime. There are no host JS externals to resolve --
    /// no shared React, no host-provided react-native, no module
    /// federation -- because each contribution has its own realm and a
    /// shared JS copy would be exactly the coupling that separation
    /// exists to avoid. The only host surface is the NativeModulaHost
    /// TurboModule behind the closed bridge. Hermes bytecode is
    /// refused: the host must be able to prepend its prelude, and
    /// bytecode would also pin a contribution to one Hermes version.
    /// Bound: the bundled app's own full Metro Debug plain-JS bundle
    /// (React/RN runtime plus four first-party entries) measured
    /// 4,449,923 bytes on 2026-12-15, so 12 MB is roughly 2.7x a real
    /// full bundle, not an externals-era allowance.
    static let maximumBundleBytes = 12_000_000
    /// This host runs the iOS bundle only. It never guesses a platform
    /// from bytes or a ref: the descriptor carries one frontend digest
    /// and ref with no platform or media-type field today, so the
    /// server must answer a platform=ios install with the iOS bundle
    /// (or grow per-platform artifacts) before registry RN can stage.
    static let platform = "ios"
    static let reactVersion = "19.2.3"
    static let reactNativeVersion = "0.87.1"
    /// Web pin, recorded here so the three shells cannot drift apart;
    /// this repo carries no react-native-web dependency.
    static let reactNativeWebVersion = "0.22.0"
    static let nativeModuleName = "NativeModulaHost"
    /// The one root component a contribution bundle registers. The host
    /// never takes a component name from the package, so a bundle cannot
    /// name a bundled first-party root.
    static let componentName = "ModulaContributionRoot"

    let moduleID: String
    let releaseID: String
    let version: String
    let sha256: String
    let distribution: RNContributionDistribution
    var placement: RNContributionPlacement = .module
    /// Prelude + verified bundle, written by the host into its own cache.
    let preparedBundleURL: URL

    /// Identity of the factory/realm: one per contribution release, so
    /// two surfaces of one contribution share its realm and no other
    /// contribution ever does.
    var realmKey: String { "\(moduleID)@\(releaseID)" }
}

enum RNContributionError: Error, Equatable {
    case policyRefused, wrongMediaType, digestMismatch, tooLarge, empty
    case notPlainJavaScript, preludeUnavailable
}

enum RNContributionPreparer {
    /// Verifies and prepares a cached release. `frontendData` is the
    /// existing verified-cache read (digest against the cache index, and
    /// against the module/panel package when one is pinned); this adds
    /// the descriptor digest when a descriptor exists, the media type,
    /// the size bound, the plain-JS rule and the policy gate, in that
    /// order, and only then writes anything.
    static func prepare(release: ModuleCachedRelease, store: ModuleArtifactStore,
                        placement: RNContributionPlacement = .module,
                        prelude: Data? = bundledPrelude(),
                        cacheRoot: URL? = nil) throws -> RNContributionPackage {
        guard release.frontendMediaType == RNContributionPackage.mediaType else {
            throw RNContributionError.wrongMediaType
        }
        let distribution = RNContributionPolicy.distribution(of: release)
        guard RNContributionPolicy.allows(distribution) else {
            throw RNContributionError.policyRefused
        }
        let data = try store.frontendData(for: release)
        if let expected = release.descriptor?.frontendSha256, expected != release.frontendSha256 {
            throw RNContributionError.digestMismatch
        }
        return try prepare(data: data, moduleID: release.moduleId, releaseID: release.releaseId,
                           version: release.version, sha256: release.frontendSha256,
                           distribution: distribution, placement: placement,
                           prelude: prelude, cacheRoot: cacheRoot)
    }

    static func prepare(data: Data, moduleID: String, releaseID: String, version: String,
                        sha256: String, distribution: RNContributionDistribution,
                        placement: RNContributionPlacement = .module,
                        prelude: Data? = bundledPrelude(),
                        cacheRoot: URL? = nil) throws -> RNContributionPackage {
        try validateBundle(data: data, sha256: sha256)
        guard let prelude, !prelude.isEmpty else { throw RNContributionError.preludeUnavailable }
        let root = cacheRoot ?? defaultCacheRoot()
        // Host-owned path from digests alone: no package string is ever a
        // path component, so a hostile id cannot traverse anywhere.
        let directory = root.appendingPathComponent(digest(Data(moduleID.utf8)), isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("\(sha256).jsbundle")
        var prepared = prelude
        prepared.append(data)
        // Rewrite unless the exact prepared bytes are already there: a
        // stale or tampered cache file is never executed on trust.
        if (try? Data(contentsOf: url)) != prepared {
            try prepared.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
        return RNContributionPackage(moduleID: moduleID, releaseID: releaseID, version: version,
                                     sha256: sha256, distribution: distribution,
                                     placement: placement, preparedBundleURL: url)
    }

    /// Bundle rules shared by staging, activation and preparation, so a
    /// bundle cannot enter the cache under rules the host would refuse
    /// at open: non-empty, bounded, digest-exact, plain JS.
    static func validateBundle(data: Data, sha256: String) throws {
        guard !data.isEmpty else { throw RNContributionError.empty }
        guard data.count <= RNContributionPackage.maximumBundleBytes else {
            throw RNContributionError.tooLarge
        }
        guard digest(data) == sha256 else { throw RNContributionError.digestMismatch }
        guard isPlainJavaScript(data) else { throw RNContributionError.notPlainJavaScript }
    }

    /// UTF-8 text with no NUL and no Hermes bytecode magic
    /// (0x1F1903C103BC1FC6, little-endian on disk).
    static func isPlainJavaScript(_ data: Data) -> Bool {
        let hermesMagic: [UInt8] = [0xC6, 0x1F, 0xBC, 0x03, 0xC1, 0x03, 0x19, 0x1F]
        if data.count >= hermesMagic.count, Array(data.prefix(hermesMagic.count)) == hermesMagic {
            return false
        }
        guard !data.contains(0) else { return false }
        return String(data: data, encoding: .utf8) != nil
    }

    static func bundledPrelude() -> Data? {
        guard let url = Bundle.main.url(forResource: "RNContributionPrelude", withExtension: "js")
        else { return nil }
        return try? Data(contentsOf: url)
    }

    static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private static func defaultCacheRoot() -> URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("Modula/RNContributions", isDirectory: true)
    }
}

/// Repeated crashes close a contribution for a while instead of letting
/// a person tap into the same failure forever. In-memory on purpose: an
/// app relaunch is a legitimate retry, and a persisted breaker would
/// need its own account-scoped purge story.
final class RNContributionCircuitBreaker: @unchecked Sendable {
    struct Limits: Sendable {
        var failures = 3
        var window: TimeInterval = 600
        var openFor: TimeInterval = 300
    }
    let limits: Limits
    private let lock = NSLock()
    private var failureTimes: [String: [Date]] = [:]
    private var openedAt: [String: Date] = [:]

    init(limits: Limits = Limits()) { self.limits = limits }

    func isOpen(_ key: String, now: Date) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard let opened = openedAt[key] else { return false }
        if now.timeIntervalSince(opened) >= limits.openFor {
            openedAt.removeValue(forKey: key)
            failureTimes.removeValue(forKey: key)
            return false
        }
        return true
    }

    func recordFailure(_ key: String, now: Date) {
        lock.lock(); defer { lock.unlock() }
        let times = failureTimes[key, default: []]
            .filter { now.timeIntervalSince($0) < limits.window } + [now]
        failureTimes[key] = times
        if times.count >= limits.failures { openedAt[key] = now }
    }

    func recordSuccess(_ key: String) {
        lock.lock(); defer { lock.unlock() }
        failureTimes.removeValue(forKey: key)
        openedAt.removeValue(forKey: key)
    }
}

/// `settings.own`: one contribution's own small settings, host-local,
/// namespaced by account and contribution digests, size-capped, deleted
/// on uninstall and on account purge. Not records, not sync, not a
/// database: preferences a contribution may lose without losing data.
enum RNContributionSettingsStore {
    static let maximumBytes = 65_536
    static let maximumKeys = 64

    static func root() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("Modula/RNSettings", isDirectory: true)
    }

    static func file(accountID: String, moduleID: String, root: URL = RNContributionSettingsStore.root()) -> URL {
        root.appendingPathComponent(RNContributionPreparer.digest(Data(accountID.utf8)), isDirectory: true)
            .appendingPathComponent("\(RNContributionPreparer.digest(Data(moduleID.utf8))).json")
    }

    static func read(accountID: String, moduleID: String, root: URL = RNContributionSettingsStore.root()) -> [String: JSONValue] {
        guard let data = try? Data(contentsOf: file(accountID: accountID, moduleID: moduleID, root: root)),
              data.count <= maximumBytes,
              case .object(let values)? = try? JSONDecoder().decode(JSONValue.self, from: data)
        else { return [:] }
        return values
    }

    /// Nil when the result would break a cap: the whole write is refused,
    /// never truncated into a half-saved settings object.
    @discardableResult
    static func write(_ values: [String: JSONValue], accountID: String, moduleID: String,
                      root: URL = RNContributionSettingsStore.root()) -> [String: JSONValue]? {
        guard values.count <= maximumKeys,
              values.keys.allSatisfy({ ProductUIFunctionInvokeContract.isPropertyName($0) }),
              let data = try? JSONEncoder().encode(JSONValue.object(values)),
              data.count <= maximumBytes else { return nil }
        let url = file(accountID: accountID, moduleID: moduleID, root: root)
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } catch { return nil }
        return values
    }

    static func remove(accountID: String, moduleID: String, root: URL = RNContributionSettingsStore.root()) {
        try? FileManager.default.removeItem(at: file(accountID: accountID, moduleID: moduleID, root: root))
    }

    static func purgeAccount(_ accountID: String, root: URL = RNContributionSettingsStore.root()) {
        try? FileManager.default.removeItem(
            at: root.appendingPathComponent(RNContributionPreparer.digest(Data(accountID.utf8)),
                                            isDirectory: true))
    }

    static func purgeAll(root: URL = RNContributionSettingsStore.root()) {
        try? FileManager.default.removeItem(at: root)
    }
}
