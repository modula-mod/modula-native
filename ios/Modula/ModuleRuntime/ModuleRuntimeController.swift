import Foundation
import Observation
import UIKit
import React
import React_RCTAppDelegate
import ReactAppDependencyProvider
import Darwin

/// What the account's installation says about a module, supplied by Product Hub.
enum ModuleInstallGate: Equatable, Sendable {
    /// Runnable installation; `descriptor` is the verified install descriptor when the
    /// store holds one (Product Hub version switching), used for the integrity check.
    case runnable(descriptor: ModuleInstallDescriptor?)
    case notInstalled
    case untrustedRelease
}

@MainActor @Observable
final class ModuleRuntimeController {
    nonisolated static let bridgeVersion = "0.1.0"
    /// Bundled RN contract still advertised as 0.1.0 so existing modules stay compatible.
    nonisolated static let hostVersion = "0.1.0"
    /// Product UI / MPS host contract. Catalogue APIs already advertise `ModulaHost.version`.
    nonisolated static let productUIHostVersion = "1.1.0"
    /// Capabilities this host implements. Anything else a manifest declares is denied.
    nonisolated static let supportedCapabilities: Set<String> = ModuleCapabilityBroker.supported
    private var factory: RCTReactNativeFactory?
    private var factoryDelegate: RuntimeDelegate?
    /// One factory (one Hermes runtime, one JS realm) per downloaded
    /// contribution release, never shared with the bundled runtime or
    /// another contribution. Dropped with its last surface.
    private var contributionRuntimes: [String: ContributionRuntime] = [:]
    let contributionCircuitBreaker = RNContributionCircuitBreaker()
    private var revocationEpochs: [String: Int] = [:]
    /// Exact releases revoked in this process. An epoch alone only ends
    /// sessions that are already open -- a fresh prepare would simply
    /// copy the new epoch -- so prepare refuses these keys outright.
    /// In-memory: the durable check is the descriptor's revoked/
    /// quarantined flags at prepare, and a revocation push or poll that
    /// re-applies this after relaunch is still server work owed.
    private var revokedKeys: Set<String> = []
    private var surfaceCloseHandlers: [String: () -> Void] = [:]
    private var surfaceResizeHandlers: [String: (Double) -> Double?] = [:]
    /// Idle teardown for the RN factory (see scheduleFactoryTeardown).
    private var factoryTeardownTask: Task<Void, Never>?
    /// Props from the previous real delivery per session, for duplicate suppression.
    private var lastDeliveredProps: [String: [String: Any]] = [:]
    private(set) var initializationCount = 0
    /// Keyed by native session ID (never exposed to JS).
    private(set) var sessions: [String: ModuleSession] = [:]
    /// Surface token → native session ID. The only way a JS request reaches a session.
    private var tokens: [String: String] = [:]
    /// Per-surface prop delivery (set by the surface's view controller).
    private var surfaceUpdaters: [String: ([String: Any]) -> Void] = [:]
    private(set) var lastSession: ModuleSession?
    private(set) var memoryWarnings = 0
    private(set) var initializationMilliseconds: Double?
    private(set) var nativeUsableMilliseconds: Double?
    private(set) var memoryBeforeRuntimeMB: Double?
    private(set) var memoryWithModuleMB: Double?
    private(set) var memoryAfterCloseMB: Double?
    private(set) var firstModuleDataReadyMilliseconds: Double?
    private(set) var firstRuntimeReadyMilliseconds: Double?
    private(set) var moduleMountMilliseconds: [Double] = []
    private(set) var manifests: [ModuleManifest] = []
    /// Raw bundled manifest JSON per module, for the integrity digest.
    /// Round 12 launch: decoded on first use (opening a module), not in `init`, which runs while
    /// AppEnvironment is built before the first frame. The typed manifests are still decoded up front.
    var manifestJSON: [String: JSONValue] {
        if let manifestJSONStorage { return manifestJSONStorage }
        let decoded = Self.manifestJSONByID(pendingManifestData)
        manifestJSONStorage = decoded
        pendingManifestData = nil
        return decoded
    }
    @ObservationIgnored private var manifestJSONStorage: [String: JSONValue]?
    @ObservationIgnored private var pendingManifestData: Data?

    nonisolated static func manifestJSONByID(_ data: Data?) -> [String: JSONValue] {
        guard let data, case .array(let items)? = try? JSONDecoder().decode(JSONValue.self, from: data) else { return [:] }
        var out: [String: JSONValue] = [:]
        for item in items { if let id = item["id"]?.string { out[id] = item } }
        return out
    }
    private(set) var accountID: String?
    private(set) var lastRejectedAction: String?
    /// Injected by AppEnvironment from Product Hub. nil (unit tests, previews) skips the gate.
    var installationGate: ((String) -> ModuleInstallGate)?
    /// The account's exact rollback closure must be freshly approved before
    /// PREVIOUS_GOOD is made ACTIVE. Missing approval fails closed.
    var rollbackEligibility: ((String, String) -> Bool)?
    var activation: ModuleActivationController?
    var productUIRecordSource: ((String, String) -> [ProductUIRecord])?
    var now: () -> Date = Date.init
    private let processStartedUptime = ProcessInfo.processInfo.systemUptime
    var state: String { factory == nil ? "uninitialized" : "initialized" }

    init(manifests injected: [ModuleManifest]? = nil, manifestJSON injectedJSON: [String: JSONValue] = [:]) {
        if let injected {
            manifests = injected
            manifestJSONStorage = injectedJSON
            return
        }
        if let url = Bundle.main.url(forResource: "manifests", withExtension: "json"),
           let data = try? Data(contentsOf: url), let values = try? JSONDecoder().decode([ModuleManifest].self, from: data) {
            manifests = values
            pendingManifestData = data
        }
    }

    func prepare(moduleID: String, environment: ModuleEnvironment, initialLocalPath: String? = nil,
                 placement: RNContributionPlacement = .module) -> ModuleSession? {
        prepare(moduleID: moduleID, environment: environment, initialLocalPath: initialLocalPath,
                recoverCorruptGame: true, placement: placement)
    }

    private func prepare(moduleID: String, environment: ModuleEnvironment, initialLocalPath: String?,
                         recoverCorruptGame: Bool,
                         placement: RNContributionPlacement = .module) -> ModuleSession? {
        let cached = activation?.active(accountID: accountID, moduleId: moduleID)
        let bundled = manifests.first(where: { $0.id == moduleID })
        guard let manifest = cached?.hostManifest ?? bundled else { return nil }
        #if DEBUG
        // Finance UI preview, Debug builds only. The code is already in
        // this binary (the Connect/diagnostic bundled-preview precedent),
        // but unlike Connect it gets NO data capability at all: the
        // descriptor is forced nil and the policy strips every scoped
        // Finance action, so the bridge denies earnings, bookkeeping,
        // biometrics and preferences alike. It creates no installation,
        // writes no catalogue state, and an untrusted release still
        // blocks below. Release builds take the ordinary gate, unchanged.
        let isFinancePreview = moduleID == FinanceBridge.moduleID
            && initialLocalPath == FinanceBridge.previewPath && cached == nil && bundled != nil
        #else
        let isFinancePreview = false
        #endif
        #if DEBUG
        // The Debug local import harness (RNLocalImportHarness): a
        // `local:` RN release in this account's verified cache has no
        // catalogue installation and never will, so the installation
        // gate cannot be the thing that decides it. Everything else
        // still decides: compatibility, the permission policy, the
        // circuit breaker, revocation, and inside the preparer the
        // policy gate, media type, manifest binding, digest, size,
        // plain-JS and production-bundle rules. No descriptor is read
        // for it -- a local import has no registry provenance, and a
        // descriptor sitting in the cache must not invent one. Release
        // builds have no such lane, and RNContributionPolicy refuses a
        // `local:` release there regardless.
        // Never a bundled id, even if the cache was written by hand.
        let isLocalRNImport = bundled == nil && (cached.map {
            $0.frontendMediaType == RNContributionPackage.mediaType
                && $0.releaseId.hasPrefix("local:")
        } ?? false)
        #else
        let isLocalRNImport = false
        #endif
        let gate = installationGate?(moduleID)
        let descriptor: ModuleInstallDescriptor? = {
            if isFinancePreview || isLocalRNImport { return nil }
            if case .runnable(let d)? = gate { return d }
            return cached?.descriptor
        }()
        let policy = ModulePolicy.grant(manifest: manifest, descriptor: descriptor,
                                        supported: Self.supportedCapabilities,
                                        bundledPreview: isFinancePreview)
        // A separate RN bundle gets the RN bridge vocabulary and the
        // identity id, nothing else: declarative capabilities, the
        // media picker, biometrics, secure storage and background work
        // are other runtimes' grants, and a manifest declaring one must
        // not carry it into a JS realm because the union in `supported`
        // happens to contain it.
        let granted = cached?.frontendMediaType == RNContributionPackage.mediaType
            ? policy.granted.intersection(
                ModuleCapabilityBroker.rnBridgeActions.union(
                    [ModulePolicy.identityUserID, RecordsOwn.capability]))
            : policy.granted
        let session = ModuleSession(manifest: manifest, environment: environment, accountID: accountID,
                                    initialLocalPath: initialLocalPath, granted: granted, now: now())
        // records.own@1: declaring the capability grants nothing. The
        // session's per-collection expansion comes only from the exact
        // reviewed permissions -- the install descriptor's granted
        // permissions for an installed release, or, for a
        // descriptor-less bundled / Debug local session, the host
        // manifest's own declared permissions -- and only for
        // collections the manifest declares. The bridge enforces this
        // map per action and per collection on every records call.
        if session.declaresRecordsOwn {
            session.recordsOwnGrants = RecordsOwn.expansion(
                productId: manifest.id,
                declaredCollections: manifest.collections ?? [],
                grantedPermissions: descriptor?.grantedPermissions ?? manifest.permissions)
            // The expanded actions join the session grant so the
            // bridge's action check can pass; the per-collection map
            // above stays the deciding gate for every records call.
            if manifest.runtime == "react-native" {
                session.grantedCapabilities.formUnion(
                    session.recordsOwnGrants.values.reduce(into: Set<String>()) { $0.formUnion($1) })
            }
        }
        session.deniedCapabilities = Set(manifest.permissions).subtracting(granted).sorted()
        session.cachedRelease = cached
        session.placement = placement
        session.revocationKey = "\(moduleID)@\(cached?.releaseId ?? "bundled")"
        session.revocationEpoch = revocationEpochs[session.revocationKey, default: 0]
        lastSession = session
        if revokedKeys.contains(session.revocationKey) {
            return blocked(session, .unavailable,
                           "This version was withdrawn, so modula will not open it. Your data is untouched.")
        }
        // Gate order: compatibility → installation → integrity → permissions → bundle/frontend.
        switch ModuleCompatibility.evaluate(manifest, hostVersions: ModuleCompatibility.advertisedHostVersions, bridgeVersion: Self.bridgeVersion) {
        case .compatible: break
        case .unsupportedRuntime:
            return blocked(session, .unavailable, "\(manifest.name) uses a runtime this app doesn’t support.")
        case .updateRequired:
            return blocked(session, .updateRequired, "\(manifest.name) needs a newer version of modula. Update the app to open it.")
        case .moduleOutdated:
            return blocked(session, .updateRequired, "This version of \(manifest.name) is too old for this app. Update it in Product Hub.")
        }
        if gate == .notInstalled, !isFinancePreview, !isLocalRNImport {
            return blocked(session, .notInstalled, "\(manifest.name) isn’t installed on your account. Install it from Product Hub to open it.")
        }
        if gate == .untrustedRelease, !isLocalRNImport {
            return blocked(session, .integrityFailed, "\(manifest.name) has no trusted installation plan for this release, so it wasn’t opened.")
        }
        if let descriptor, ModuleReleaseVerifier.verify(moduleID: moduleID, bundledManifest: manifestJSON[moduleID], descriptor: descriptor) != nil {
            return blocked(session, .integrityFailed, "\(manifest.name) didn’t pass its integrity check, so it wasn’t opened.")
        }
        if !policy.requiredDenied.isEmpty {
            return blocked(session, .permissionDenied, "\(manifest.name) needs permissions that aren’t granted for this installation.")
        }
        if let cached, cached.gameSha256 != nil {
            do {
                _ = try activation?.store.frontendData(for: cached)
                session.webGameEntry = try activation?.store.verifiedGameEntry(for: cached)
                guard session.webGameEntry != nil else { throw WebGamePackageError.invalid("cache unavailable") }
                session.runtimeKind = .webGame
                session.state = .ready
            } catch {
                if recoverCorruptGame, let accountID, let activation,
                   let previous = activation.store.release(in: .previousGood, accountID: accountID, moduleId: moduleID),
                   previous.hostManifest.runtime == "web-game",
                   rollbackEligibility?(moduleID, previous.releaseId) == true,
                   trustedPreviousGame(previous, moduleID: moduleID),
                   ModuleCompatibility.evaluate(previous.hostManifest,
                                                hostVersions: ModuleCompatibility.advertisedHostVersions,
                                                bridgeVersion: Self.bridgeVersion) == .compatible,
                   ModulePolicy.grant(manifest: previous.hostManifest, descriptor: previous.descriptor,
                                      supported: Self.supportedCapabilities).requiredDenied.isEmpty,
                   (try? activation.store.frontendData(for: previous)) != nil,
                   (try? activation.store.verifiedGameEntry(for: previous)) != nil,
                   (try? activation.rollback(accountID: accountID, moduleId: moduleID,
                                             reason: "active-game-integrity")) != nil {
                    return prepare(moduleID: moduleID, environment: environment,
                                   initialLocalPath: initialLocalPath, recoverCorruptGame: false)
                }
                return blocked(session, .integrityFailed, "\(manifest.name) failed game package verification.")
            }
        } else if manifest.runtime == "web-game" {
            return blocked(session, .integrityFailed, "\(manifest.name) has no verified game package.")
        } else if let cached, cached.frontendMediaType == ProductUIDocument.mediaType {
            do {
                let data = try activation?.store.frontendData(for: cached) ?? Data()
                let frontend = try ProductUIDocument.parse(data: data, productId: cached.moduleId, version: cached.version)
                guard SemverRange.satisfies(Self.productUIHostVersion, range: frontend.hostRuntimeRange),
                      frontend.requiredCapabilities.allSatisfy(ModuleCapabilityBroker.hostSupports) else {
                    return blocked(session, .updateRequired, "\(manifest.name) needs a newer version of modula. Update the app to open it.")
                }
                session.productUI = frontend
                session.runtimeKind = .declarativeProductUI
                session.state = .ready
            } catch {
                return blocked(session, .integrityFailed, "\(manifest.name) didn’t pass its frontend integrity check, so it wasn’t opened.")
            }
        } else if let cached, cached.frontendMediaType == RNContributionPackage.mediaType {
            // A separate RN bundle. Policy first (inside the preparer,
            // before any bytes are read for execution), then the verified
            // cache digest, the descriptor digest, plain JS and the size
            // bound. A refusal is a host state, never a fallback to the
            // bundled runtime or an older release.
            if contributionCircuitBreaker.isOpen(session.revocationKey, now: now()) {
                return blocked(session, .failed,
                               "\(manifest.name) kept failing, so modula closed it for a few minutes. Your data is untouched.")
            }
            // The descriptor policy and the verifier approved must be
            // the descriptor for these exact cached bytes. The general
            // verifier above deliberately does not bind a cached slot
            // (a declarative slot can lag the installed release and the
            // shell says so); downloaded code gets no such latitude.
            if let descriptor,
               ModuleReleaseVerifier.verify(moduleID: moduleID, bundledManifest: manifestJSON[moduleID],
                                            descriptor: descriptor, cachedRelease: cached) != nil {
                return blocked(session, .integrityFailed,
                               "\(manifest.name) didn’t pass its integrity check, so it wasn’t opened.")
            }
            do {
                guard let activation else { throw RNContributionError.preludeUnavailable }
                session.rnPackage = try RNContributionPreparer.prepare(
                    release: cached, store: activation.store, descriptor: descriptor,
                    placement: placement)
                session.runtimeKind = .downloadedReactNative
            } catch RNContributionError.policyRefused {
                return blocked(session, .unavailable,
                               "\(manifest.name) is downloaded code, which this build of modula does not run.")
            } catch {
                return blocked(session, .integrityFailed,
                               "\(manifest.name) didn’t pass its bundle integrity check, so it wasn’t opened.")
            }
        } else if cached != nil {
            // A cached release of an unknown media type is refused, never
            // guessed from bytes and never a fallback to the bundled
            // runtime under the cached manifest.
            return blocked(session, .unavailable,
                           "\(manifest.name) uses a format this app doesn’t support.")
        }
        ModulaLog.runtime.debug("Preparing module surface")
        sessions[session.id] = session
        tokens[session.surfaceToken] = session.id
        if session.runtimeKind == .bundledReactNative,
           ProcessInfo.processInfo.arguments.contains("--runtime-unavailable") ||
            Bundle.main.url(forResource: "main", withExtension: "jsbundle") == nil {
            session.state = .unavailable
            session.error = "The module bundle is unavailable."
        }
        return session
    }

    private func trustedPreviousGame(_ release: ModuleCachedRelease, moduleID: String) -> Bool {
        guard release.moduleId == moduleID, release.gameSha256 != nil else { return false }
        if let descriptor = release.descriptor {
            return descriptor.registryReleaseId == release.releaseId && descriptor.version == release.version &&
                ModuleReleaseVerifier.verify(moduleID: moduleID, bundledManifest: manifestJSON[moduleID],
                                             descriptor: descriptor) == nil
        }
        // Product Hub verifies signed game registry facts before writing this
        // account slot; local development packages use local: release IDs.
        return release.releaseId == "module-release:\(moduleID):\(release.version)" && release.runtimeSha256 != nil
    }

    private func blocked(_ session: ModuleSession, _ state: ModuleSession.State, _ message: String) -> ModuleSession {
        session.state = state
        session.error = message
        session.isValid = false
        return session
    }

    /// Why `prepare` would refuse a module before creating a session (nil when it can try).
    nonisolated static func unavailableReason(for moduleID: String, in manifests: [ModuleManifest]) -> String? {
        guard let manifest = manifests.first(where: { $0.id == moduleID }) else {
            return "This module isn’t included in this version of modula."
        }
        switch ModuleCompatibility.evaluate(manifest, hostVersions: ModuleCompatibility.advertisedHostVersions, bridgeVersion: bridgeVersion) {
        case .compatible: return nil
        case .unsupportedRuntime: return "\(manifest.name) uses a runtime this app doesn’t support."
        case .updateRequired: return "\(manifest.name) needs a newer version of modula. Update the app to open it."
        case .moduleOutdated: return "This version of \(manifest.name) is too old for this app. Update it in Product Hub."
        }
    }

    func unavailableReason(for moduleID: String) -> String? { Self.unavailableReason(for: moduleID, in: manifests) }

    /// Resolve the session for a JS request from its surface token only. The JS-supplied
    /// module ID must match the bound module; a native session ID is never accepted.
    func session(forToken token: String, moduleID: String) -> ModuleSession? {
        guard let id = tokens[token], let session = sessions[id], session.surfaceToken == token,
              session.manifest.id == moduleID else { return nil }
        return session
    }

    func setAccount(_ id: String?) {
        guard id != accountID else { return }
        revokeAll()
        accountID = id
    }
    func revokeAll() {
        for session in Array(sessions.values) {
            fail(session, message: "This module session ended. Close and reopen after signing in.")
            unmount(session)
        }
    }

    /// Valid, unexpired, registered, same account. Authorized activity renews the TTL;
    /// expiry ends the session into the `expired` host state.
    func authorize(_ session: ModuleSession, renew: Bool = true) -> Bool {
        guard session.isValid, sessions[session.id] === session, session.accountID == accountID,
              !revokedKeys.contains(session.revocationKey),
              session.revocationEpoch == revocationEpochs[session.revocationKey, default: 0]
        else { return false }
        let current = now()
        guard session.expiresAt > current else { expire(session); return false }
        if renew, session.state != .suspended { session.renew(now: current) }
        return true
    }
    func expire(_ session: ModuleSession) {
        guard session.isValid else { return }
        deliver("unmounted", to: session)
        session.isValid = false
        release(session)
        session.state = .expired
        session.error = "\(session.manifest.name) was closed after 15 minutes without activity."
    }
    func reject(_ reason: String) { lastRejectedAction = reason }

    /// Server revocation/quarantine of one exact release, applied to
    /// surfaces that are already open: the epoch moves first, so no
    /// in-flight reply can be authorised after this returns, then the
    /// surfaces and their realm are torn down. User data is untouched
    /// and no older release is substituted.
    func bumpRevocationEpoch(moduleID: String, releaseID: String) {
        let key = "\(moduleID)@\(releaseID)"
        revocationEpochs[key, default: 0] += 1
        // And it stays revoked: reopening must not undo a revocation.
        revokedKeys.insert(key)
        for session in Array(sessions.values) where session.revocationKey == key {
            fail(session, message: "This version was withdrawn, so modula closed it. Your data is untouched.")
            unmount(session)
        }
        contributionRuntimes.removeValue(forKey: key)
    }

    /// The placement owns dismissal and size; JS only asks.
    func registerSurfaceHandlers(_ session: ModuleSession, close: (() -> Void)? = nil,
                                 resize: ((Double) -> Double?)? = nil) {
        if let close { surfaceCloseHandlers[session.id] = close }
        if let resize { surfaceResizeHandlers[session.id] = resize }
    }
    func requestSurfaceClose(_ session: ModuleSession) -> Bool {
        guard let close = surfaceCloseHandlers[session.id] else { return false }
        close()
        return true
    }
    func requestSurfaceResize(_ session: ModuleSession, height: Double) -> Double? {
        surfaceResizeHandlers[session.id]?(height)
    }

    func markNativeUsable() {
        guard nativeUsableMilliseconds == nil else { return }
        nativeUsableMilliseconds = (ProcessInfo.processInfo.systemUptime - processStartedUptime) * 1_000
    }

    func makeSurface(_ session: ModuleSession) -> UIView? {
        ModulaLog.runtime.debug("Creating module surface, valid \(session.isValid)")
        guard session.isValid else { return nil }
        if session.runtimeKind == .declarativeProductUI || session.runtimeKind == .webGame { return nil }
        if session.runtimeKind == .downloadedReactNative { return makeContributionSurface(session) }
        guard !ProcessInfo.processInfo.arguments.contains("--runtime-unavailable"),
              Bundle.main.url(forResource: "main", withExtension: "jsbundle") != nil else {
            session.state = .unavailable
            session.error = "The module bundle is unavailable."
            return nil
        }
        if factory == nil {
            session.state = .startingRuntime
            memoryBeforeRuntimeMB = residentMemoryMB()
            let start = ContinuousClock.now
            let delegate = RuntimeDelegate()
            delegate.dependencyProvider = RCTAppDependencyProvider()
            factoryDelegate = delegate
            factory = RCTReactNativeFactory(delegate: delegate)
            initializationCount += 1
            initializationMilliseconds = start.duration(to: .now).milliseconds
            ModulaLog.runtime.info("Runtime factory initialized")
        }
        // A new surface cancels a pending idle teardown.
        factoryTeardownTask?.cancel()
        factoryTeardownTask = nil
        session.state = .loadingModule
        let props = initialProperties(for: session)
        let view = factory?.rootViewFactory.view(withModuleName: "ModulaModuleRoot", initialProperties: props)
        if let hosting = view as? RCTSurfaceHostingProxyRootView {
            // Per-surface delivery: lifecycle/appearance updates become new root props of
            // this surface only. Nothing is broadcast to the shared JS context.
            surfaceUpdaters[session.id] = { [weak hosting] props in hosting?.appProperties = props }
        }
        Task { [weak self, weak session] in
            try? await Task.sleep(for: .seconds(20))
            guard let self, let session, session.isValid, session.state == .loadingModule else { return }
            self.fail(session, message: "The module did not become ready. Try again.",
                      countTowardsBreaker: true)
        }
        return view
    }

    /// One contribution, one factory, one Hermes realm. The bundle is
    /// the host-prepared file (prelude + digest-verified bytes); the
    /// component name is the host's, so a bundle cannot name a bundled
    /// first-party root, and the only native module it is meant to reach
    /// is `NativeModulaHost` through the same closed bridge.
    private func makeContributionSurface(_ session: ModuleSession) -> UIView? {
        guard let package = session.rnPackage,
              !ProcessInfo.processInfo.arguments.contains("--runtime-unavailable"),
              FileManager.default.fileExists(atPath: package.preparedBundleURL.path) else {
            session.state = .unavailable
            session.error = "The contribution bundle is unavailable."
            return nil
        }
        let runtime: ContributionRuntime
        if let existing = contributionRuntimes[package.realmKey] {
            runtime = existing
        } else {
            session.state = .startingRuntime
            let delegate = ContributionRuntimeDelegate(bundleURL: package.preparedBundleURL)
            delegate.dependencyProvider = RCTAppDependencyProvider()
            runtime = ContributionRuntime(factory: RCTReactNativeFactory(delegate: delegate),
                                          delegate: delegate)
            contributionRuntimes[package.realmKey] = runtime
            initializationCount += 1
            ModulaLog.runtime.info("Contribution runtime initialized")
        }
        session.state = .loadingModule
        let view = runtime.factory.rootViewFactory.view(
            withModuleName: RNContributionPackage.componentName,
            initialProperties: initialProperties(for: session))
        if let hosting = view as? RCTSurfaceHostingProxyRootView {
            surfaceUpdaters[session.id] = { [weak hosting] props in hosting?.appProperties = props }
        }
        Task { [weak self, weak session] in
            try? await Task.sleep(for: .seconds(20))
            guard let self, let session, session.isValid, session.state == .loadingModule else { return }
            self.fail(session, message: "The contribution did not become ready. Try again.",
                      countTowardsBreaker: true)
        }
        return view
    }

    func initialProperties(for session: ModuleSession) -> [String: Any] {
        let userID: Any = session.grantedCapabilities.contains(ModulePolicy.identityUserID) ? (session.accountID as Any? ?? NSNull()) : NSNull()
        return [
            "surfaceToken": session.surfaceToken, "moduleID": session.manifest.id,
            "bridgeVersion": Self.bridgeVersion, "environment": session.environment.dictionary,
            "userID": userID, "signedIn": session.accountID != nil,
            "initialPath": session.initialLocalPath as Any? ?? NSNull(),
            "placement": session.placement.rawValue,
            "lifecycle": session.lastEvent, "eventSequence": session.eventSequence,
        ]
    }

    func ready(_ session: ModuleSession) {
        guard session.isValid, session.state == .loadingModule else { return }
        session.state = .ready
        session.loadMilliseconds = session.startedAt.duration(to: .now).milliseconds
        if firstRuntimeReadyMilliseconds == nil { firstRuntimeReadyMilliseconds = session.loadMilliseconds }
        if let duration = session.loadMilliseconds { moduleMountMilliseconds.append(duration) }
        memoryWithModuleMB = residentMemoryMB()
        if session.rnPackage != nil { contributionCircuitBreaker.recordSuccess(session.revocationKey) }
        deliver("active", to: session)
        ModulaLog.runtime.info("Module ready in \(session.loadMilliseconds ?? 0) ms")
    }
    func fail(_ session: ModuleSession, message: String = "This module failed to load.",
              countTowardsBreaker: Bool = false) {
        session.state = .failed
        session.error = message
        // Only a contribution's own failure counts: revocation, account
        // change and expiry are the host closing it, not it crashing.
        if countTowardsBreaker, session.rnPackage != nil {
            contributionCircuitBreaker.recordFailure(session.revocationKey, now: now())
        }
        // A failed contribution is stopped, not merely labelled: the
        // session is invalidated and released here, which drops its
        // factory/realm with its last surface, and every placement
        // stops mounting it (ModuleSession.canMountReactNative), so
        // SwiftUI dismantles the surface and its stop() runs. Without
        // this the tab/panel host kept a watchdog-failed Hermes realm
        // running behind a valid session. The bundled runtime keeps
        // its existing behaviour: the module route dismantles it.
        if session.rnPackage != nil {
            session.isValid = false
            release(session)
        }
    }
    func dataReady(_ session: ModuleSession) {
        guard authorize(session), session.state == .ready else { return }
        session.dataReadyMilliseconds = session.startedAt.duration(to: .now).milliseconds
        if firstModuleDataReadyMilliseconds == nil { firstModuleDataReadyMilliseconds = session.dataReadyMilliseconds }
    }

    /// Host hidden (tab switch, a route pushed on top): keep the surface and its React
    /// state alive; the TTL is not renewed while suspended.
    func suspend(_ session: ModuleSession) {
        guard session.isValid, session.state == .ready || session.state == .loadingModule else { return }
        if session.state == .ready { session.state = .suspended }
        deliver("suspended", to: session)
    }
    /// Host visible again. An expired session moves to the expired state instead.
    func resume(_ session: ModuleSession) {
        guard session.isValid, sessions[session.id] === session else { return }
        guard session.expiresAt > now() else { expire(session); return }
        if session.state == .suspended { session.state = .ready }
        session.renew(now: now())
        deliver("resumed", to: session)
    }

    /// Real teardown: the hosting view was removed (closed, popped, account change).
    func unmount(_ session: ModuleSession) {
        ModulaLog.runtime.debug("Unmounting module surface")
        guard session.isValid else { release(session); return }
        deliver("unmounted", to: session)
        session.isValid = false
        release(session)
        memoryAfterCloseMB = residentMemoryMB()
        if session.state != .failed { session.state = .idle }
    }
    private func release(_ session: ModuleSession) {
        sessions.removeValue(forKey: session.id)
        tokens.removeValue(forKey: session.surfaceToken)
        surfaceUpdaters.removeValue(forKey: session.id)
        lastDeliveredProps.removeValue(forKey: session.id)
        surfaceCloseHandlers.removeValue(forKey: session.id)
        surfaceResizeHandlers.removeValue(forKey: session.id)
        // Real teardown of a contribution realm with its last surface:
        // no idle Hermes heap, no bridge threads, no JS state to revive.
        if let package = session.rnPackage,
           !sessions.values.contains(where: { $0.rnPackage?.realmKey == package.realmKey }) {
            contributionRuntimes.removeValue(forKey: package.realmKey)
        }
        if sessions.isEmpty { scheduleFactoryTeardown() }
    }

    /// Speed: the RN factory (JS runtime, bridge threads, heap) used to stay resident
    /// for the whole app session after one module open. Once the last session is
    /// gone, tear it down after 60 s idle — long enough that a quick reopen reuses
    /// it, short enough that it doesn't sit resident all session. The next open
    /// re-creates it in makeSurface(); tab switches still only suspend (see
    /// ModuleHost), so this fires only on real unmounts.
    private func scheduleFactoryTeardown() {
        factoryTeardownTask?.cancel()
        factoryTeardownTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(60))
            guard let self, !Task.isCancelled, self.sessions.isEmpty else { return }
            self.factory = nil
            self.factoryDelegate = nil
            ModulaLog.runtime.info("Runtime factory torn down after 60 s idle")
        }
    }
    func update(_ environment: ModuleEnvironment, session: ModuleSession) {
        guard session.isValid, environment != session.environment else { return }
        session.environment = environment
        deliver("appearanceChanged", to: session)
    }
    func lifecycle(_ name: String) {
        if name == "memoryPressure" { memoryWarnings += 1 }
        for session in sessions.values {
            if name == "backgrounded" && session.state == .ready { session.state = .suspended }
            if name == "active" && session.state == .suspended { session.state = .ready }
            deliver(name, to: session)
        }
    }

    /// Delivers one event to one surface by updating that surface's root props.
    /// Returns the props delivered (unit tests assert per-surface isolation on these).
    @discardableResult
    func deliver(_ name: String, to session: ModuleSession) -> [String: Any] {
        session.eventSequence += 1
        session.lastEvent = name
        let props = initialProperties(for: session)
        // Speed: lifecycle events (foreground/background/memory pressure) used to
        // re-set the entire root-props dict on every session even when nothing had
        // changed, forcing a JS-side re-render each time. A repeat of the same
        // event with identical props is a no-op for JS, so skip the updater call.
        // The full dict is still delivered whenever anything actually changed:
        // partial delivery is not safe here because appProperties replaces the
        // whole props object and the JS root component lives outside this repo.
        if let last = lastDeliveredProps[session.id],
           name == (last["lifecycle"] as? String),
           Self.propsEqualIgnoringSequence(props, last) {
            return props
        }
        lastDeliveredProps[session.id] = props
        surfaceUpdaters[session.id]?(props)
        eventObserver?(session.id, props)
        return props
    }

    /// Deep equality of two root-props dicts, ignoring the monotonically increasing
    /// `eventSequence` (it changes on every delivery by construction).
    private nonisolated static func propsEqualIgnoringSequence(_ a: [String: Any], _ b: [String: Any]) -> Bool {
        var a = a, b = b
        a.removeValue(forKey: "eventSequence")
        b.removeValue(forKey: "eventSequence")
        return NSDictionary(dictionary: a).isEqual(to: b)
    }
    /// Test/diagnostic tap: (native session ID, props delivered to that surface).
    var eventObserver: ((String, [String: Any]) -> Void)?
}

/// Capability policy. The effective grant is manifest ∩ host-supported ∩ (when the
/// installation carries a verified install descriptor) what the registry granted, mapped
/// from registry vocabulary (`storage:records` or `records:*`) to host actions (`backend.records.*`).
enum ModulePolicy {
    static let identityUserID = "identity.userID"
    /// Host capability prefix → legacy registry permission that must be granted for it.
    static let registryPermission: [(prefix: String, permission: String)] = [("backend.records.", "storage:records")]

    struct Grant: Equatable { let granted: Set<String>; let denied: [String]; let requiredDenied: [String] }

    static func grant(manifest: ModuleManifest, descriptor: ModuleInstallDescriptor?, supported: Set<String>,
                      bundledPreview: Bool = false) -> Grant {
        let declared = Set(manifest.permissions)
        var granted = declared.intersection(supported)
        // Finance actions are grantable only to the Finance module itself,
        // whatever another manifest declares.
        if manifest.id != FinanceBridge.moduleID {
            granted = granted.filter { !FinanceBridge.isScoped($0) }
        }
        var withheld: Set<String> = []
        // Bundled Finance code is not an installation. A nil descriptor is
        // reachable (catalogue not loaded yet, an installation with no
        // verified descriptor), and the server deliberately has no
        // install gate of its own, so this is the mechanism that makes
        // "not installable until a real published product exists" true in
        // code: scoped capabilities are granted only under a descriptor
        // that names the Finance module. They land in withheld, so the
        // session blocks as permission-denied instead of opening broken.
        let scoped = granted.filter(FinanceBridge.isScoped)
        if bundledPreview, manifest.id == FinanceBridge.moduleID {
            // Zero-grant preview: scoped actions are removed, not granted
            // and not "required", so the screens can be looked at while
            // every Finance bridge call still answers PERMISSION_DENIED.
            // A descriptor, even a real one, changes nothing here.
            granted.subtract(scoped)
        } else if !scoped.isEmpty, descriptor?.moduleId != FinanceBridge.moduleID {
            withheld.formUnion(scoped)
            granted.subtract(scoped)
        }
        if let descriptor {
            let allowed = Set(descriptor.grantedPermissions)
            for capability in granted where !registryAllows(capability, granted: allowed) {
                withheld.insert(capability)
            }
            granted.subtract(withheld)
        }
        let denied = declared.subtracting(granted).sorted()
        // Declared capabilities the registry withheld make the module unusable: block it
        // natively (permission-denied state). Capabilities this host doesn't implement are
        // denied per call instead (PERMISSION_DENIED / UNSUPPORTED_ACTION).
        return Grant(granted: granted, denied: denied, requiredDenied: withheld.sorted())
    }

    /// Host record actions covered by the registry grants on an installation.
    static func hostCapabilities(coveredBy granted: [String]) -> [String] {
        let allowed = Set(granted)
        var covered = ModuleCapabilityBroker.supported.filter { capability in
            capability.hasPrefix("backend.records.") && registryAllows(capability, granted: allowed)
        }.sorted()
        if granted.contains(where: { $0.hasPrefix("media:") && ($0.hasSuffix(":read") || $0.hasSuffix(":write")) }) {
            covered.append("mediaPicker")
        }
        if granted.contains(where: { $0.hasPrefix("sharing:") }) {
            covered.append("share")
        }
        return Array(Set(covered)).sorted()
    }

    /// Places a registry permission in the review list by its vocabulary family.
    /// New ids that follow the published patterns do not require a host rebuild.
    static func classify(_ permission: String) -> String {
        let parts = permission.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        guard let head = parts.first, !head.isEmpty else { return "unrecognized" }
        let action = parts.last ?? ""
        switch head {
        case "records":
            return parts.count >= 3 && ["read", "write", "delete"].contains(action) ? "records" : "unrecognized"
        case "media":
            return parts.count >= 3 && ["read", "write"].contains(action) ? "media" : "unrecognized"
        case "sharing":
            return parts.count >= 3 && ["read", "write"].contains(action) ? "sharing" : "unrecognized"
        case "files":
            return parts.count >= 2 ? "files" : "unrecognized"
        case "schemas", "routes", "events", "search", "widgets", "plugins", "connectors",
             "profile-tabs", "board-surfaces", "tools":
            return "server"
        case "functions":
            return "server"
        case "settings":
            return parts.count >= 2 && parts[1] == "register" ? "server" : "settings"
        case "notifications":
            return "notifications"
        case "jobs":
            return "jobs"
        case "ai":
            return "ai"
        case "network":
            return "network"
        case "dimon":
            return "dimon"
        case "finance":
            return parts.count == 3 && ["earnings", "bookkeeping"].contains(parts[1])
                && ["read", "write"].contains(action) ? "finance" : "unrecognized"
        default:
            // Future families stay reviewable without a native rebuild.
            return parts.count >= 2 ? String(head.prefix(40)) : "unrecognized"
        }
    }

    static func registryAllows(_ capability: String, granted: Set<String>) -> Bool {
        if capability.hasPrefix("finance.") {
            // Earnings and bookkeeping need their registry grant; device
            // preferences and biometrics touch no account data. An action
            // outside the closed vocabulary is never allowed.
            guard FinanceBridge.actions.contains(capability) else { return false }
            guard let permission = FinanceBridge.registryPermission(for: capability) else { return true }
            return granted.contains(permission)
        }
        // Bridge v1 data actions carry their registry grant like the
        // record actions do. Host-local actions (settings.own,
        // surface.*, share.host, diagnostics.log) have no registry
        // vocabulary yet, so the manifest declaration is their gate and
        // the server needs a permission family for them before a
        // downloaded third-party contribution could ever be reviewed.
        if capability == RNBridgeV1.recordsQuery {
            return granted.contains("storage:records")
                || granted.contains { $0.hasPrefix("records:") && $0.hasSuffix(":read") }
        }
        if capability == RNBridgeV1.functionInvoke {
            return granted.contains("functions:register")
        }
        guard let rule = registryPermission.first(where: { capability.hasPrefix($0.prefix) }) else { return true }
        if granted.contains(rule.permission) { return true }
        guard capability.hasPrefix("backend.records.") else { return false }
        let suffix: String
        switch capability {
        case "backend.records.list", "backend.records.get": suffix = ":read"
        case "backend.records.create", "backend.records.update": suffix = ":write"
        case "backend.records.delete": suffix = ":delete"
        default: return false
        }
        return granted.contains { $0.hasPrefix("records:") && $0.hasSuffix(suffix) }
    }
}

/// Release integrity before any module JS runs. The install descriptor Product Hub
/// verified against the registry is re-checked here: its own digest must recompute, it
/// must name this module, and it must not be revoked/quarantined. When the bundled
/// manifest JSON is available and the descriptor carries `manifest.bundledManifestSha256`
/// (reserved; the registry doesn't publish a per-platform bundled digest yet), the
/// canonical SHA-256 of the bundled manifest must equal it.
enum ModuleReleaseVerifier {
    enum Failure: Equatable { case descriptorDigest, wrongModule, revoked, bundledDigest, releaseBinding }

    /// A descriptor names one exact cached release: registry release
    /// id, version and frontend digest, all three, with a missing
    /// frontend digest counting as no binding at all.
    static func binds(_ descriptor: ModuleInstallDescriptor, to release: ModuleCachedRelease) -> Bool {
        descriptor.moduleId == release.moduleId
            && descriptor.registryReleaseId == release.releaseId
            && descriptor.version == release.version
            && descriptor.frontendSha256 == release.frontendSha256
    }

    static func verify(moduleID: String, bundledManifest: JSONValue?, descriptor: ModuleInstallDescriptor,
                       cachedRelease: ModuleCachedRelease? = nil) -> Failure? {
        guard descriptor.computedSha256 == descriptor.descriptorSha256 else { return .descriptorDigest }
        guard descriptor.moduleId == moduleID else { return .wrongModule }
        if descriptor.revoked || descriptor.quarantined { return .revoked }
        if let cachedRelease, !binds(descriptor, to: cachedRelease) { return .releaseBinding }
        if let expected = descriptor.raw["manifest"]?["bundledManifestSha256"]?.string {
            guard let bundledManifest, CanonicalJSON.sha256Hex(bundledManifest) == expected else { return .bundledDigest }
        }
        return nil
    }
}

private func residentMemoryMB() -> Double? {
    var info = mach_task_basic_info()
    var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info_data_t>.size / MemoryLayout<natural_t>.size)
    let result = withUnsafeMutablePointer(to: &info) { pointer in
        pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { rebound in
            task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), rebound, &count)
        }
    }
    return result == KERN_SUCCESS ? Double(info.resident_size) / 1_048_576 : nil
}

private final class RuntimeDelegate: RCTDefaultReactNativeFactoryDelegate {
    override func bundleURL() -> URL? {
        Bundle.main.url(forResource: "main", withExtension: "jsbundle")
    }
}

/// The delegate holds one host-prepared file URL and nothing else. It
/// never resolves a package-supplied path, a remote URL or Metro.
private final class ContributionRuntimeDelegate: RCTDefaultReactNativeFactoryDelegate {
    private let url: URL
    init(bundleURL: URL) {
        url = bundleURL
        super.init()
    }
    override func bundleURL() -> URL? { url }
}

@MainActor
private final class ContributionRuntime {
    let factory: RCTReactNativeFactory
    let delegate: ContributionRuntimeDelegate
    init(factory: RCTReactNativeFactory, delegate: ContributionRuntimeDelegate) {
        self.factory = factory
        self.delegate = delegate
    }
}

extension Duration {
    var milliseconds: Double { Double(components.seconds) * 1000 + Double(components.attoseconds) / 1e15 }
}
private extension ModuleEnvironment {
    var dictionary: [String: Any] {
        ["designContractVersion": designContractVersion, "colorScheme": colorScheme, "theme": theme,
         "darkStyle": darkStyle, "lightStyle": lightStyle, "oled": oled, "accent": accent, "fontFamily": fontFamily,
         "density": density, "motionPersonality": motionPersonality, "hapticIntensity": hapticIntensity,
         "contrastPreference": contrastPreference, "transparencyPreference": transparencyPreference,
         "iconStyle": iconStyle, "interfaceShape": interfaceShape, "moduleBranding": moduleBranding,
         "reduceMotion": reduceMotion, "textScale": textScale]
    }
}
