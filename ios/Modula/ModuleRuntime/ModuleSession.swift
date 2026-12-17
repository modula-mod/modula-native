import Foundation
import Observation
import Security

struct ModuleManifest: Codable, Sendable {
    let id: String
    let name: String
    let version: String
    let runtime: String
    let entry: String
    let permissions: [String]
    /// Semver range (bare version = caret), see `SemverRange`.
    let minHostVersion: String
    /// Semver range (bare version = caret), see `SemverRange`.
    let minBridgeVersion: String
    let collections: [String]?
}

@MainActor @Observable
final class ModuleSession: Identifiable {
    enum State: String {
        case idle, preparing, startingRuntime, loadingModule, ready, suspended, failed, unavailable
        case notInstalled, integrityFailed, updateRequired, permissionDenied, expired
    }
    static let timeToLive: TimeInterval = 15 * 60
    /// Native-only identity. Never sent to JavaScript.
    let id = UUID().uuidString
    /// Per-surface capability handed only to this surface's root props. Requests resolve
    /// the session from this token; it is never included in any event.
    let surfaceToken: String = ModuleSession.randomToken()
    let manifest: ModuleManifest
    var runtimeKind: ModuleRuntimeKind = .bundledReactNative
    var productUI: ProductUIDocument?
    var webGameEntry: URL?
    /// A downloaded RN contribution's verified, prelude-prepared bundle.
    var rnPackage: RNContributionPackage?
    var placement: RNContributionPlacement = .module
    /// Revocation identity and the epoch this session was issued under.
    /// A bump for the same contribution release ends the session even
    /// mid-renewal, so a long-lived surface cannot outrun a revocation.
    var revocationKey = ""
    var revocationEpoch = 0
    var cachedRelease: ModuleCachedRelease?
    var state: State = .preparing
    var environment: ModuleEnvironment
    var error: String?
    /// Capabilities the policy withheld (shown by the permission-denied host state).
    var deniedCapabilities: [String] = []
    /// Effective grant: manifest ∩ install-descriptor grant ∩ host-supported.
    var grantedCapabilities: Set<String>
    /// The records.own@1 expansion for this session: collection ->
    /// the exact bridge actions the permission review granted for
    /// that collection (see `RecordsOwn.expansion`). Empty unless the
    /// manifest declares `records.own@1`; on a session that declares
    /// it, this map -- not the action-level grant set alone -- decides
    /// every records action, per collection.
    var recordsOwnGrants: [String: Set<String>] = [:]
    /// Whether this session's manifest declares the MPS 1.1
    /// `records.own@1` capability. Declaring is never itself a grant.
    var declaresRecordsOwn: Bool { manifest.permissions.contains(RecordsOwn.capability) }
    let startedAt = ContinuousClock.now
    var loadMilliseconds: Double?
    var dataReadyMilliseconds: Double?
    var isValid = true
    let accountID: String?
    let initialLocalPath: String?
    var expiresAt: Date
    /// Monotonic per-surface event sequence delivered with root props.
    var eventSequence = 0
    var lastEvent = "mounted"

    init(manifest: ModuleManifest, environment: ModuleEnvironment, accountID: String? = nil,
         initialLocalPath: String? = nil, granted: Set<String>? = nil, now: Date = Date()) {
        self.accountID = accountID
        self.manifest = manifest
        self.environment = environment
        self.initialLocalPath = initialLocalPath
        self.grantedCapabilities = granted ?? Set(manifest.permissions)
        self.expiresAt = now.addingTimeInterval(Self.timeToLive)
    }

    func renew(now: Date) { expiresAt = now.addingTimeInterval(Self.timeToLive) }

    /// Whether a placement may keep a React Native surface mounted.
    /// One rule for the module route and the tab/panel host, so a
    /// watchdog-failed, expired or gate-blocked session cannot stay
    /// mounted -- and its realm running -- in one placement while the
    /// other shows a host state.
    var canMountReactNative: Bool {
        isValid && [.preparing, .startingRuntime, .loadingModule, .ready, .suspended].contains(state)
    }

    nonisolated static func randomToken() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        precondition(status == errSecSuccess, "Secure random unavailable")
        return bytes.map { String(format: "%02x", $0) }.joined()
    }
}
