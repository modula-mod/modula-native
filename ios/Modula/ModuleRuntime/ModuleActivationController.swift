import CryptoKit
import Foundation
import os

private let activationLog = Logger(subsystem: "digital.modula.native", category: "ModuleActivation")

struct ModulePermissionReview: Equatable, Sendable {
    var moduleId: String
    var releaseId: String
    var descriptorRevision: String
    var granted: [String]
    var denied: [String]
    var reviewedAt: Date
}

/// Exact-release permission reviews. Grants never carry across an added permission.
@MainActor
final class ModulePermissionReviewStore {
    private var reviews: [String: ModulePermissionReview] = [:]

    func key(moduleId: String, releaseId: String) -> String { "\(moduleId)::\(releaseId)" }

    func review(moduleId: String, releaseId: String) -> ModulePermissionReview? {
        reviews[key(moduleId: moduleId, releaseId: releaseId)]
    }

    func record(_ review: ModulePermissionReview) {
        reviews[key(moduleId: review.moduleId, releaseId: review.releaseId)] = review
    }

    func allows(moduleId: String, releaseId: String, requested: [String]) -> Bool {
        guard let review = review(moduleId: moduleId, releaseId: releaseId) else { return requested.isEmpty }
        let granted = Set(review.granted)
        return requested.allSatisfy { granted.contains($0) }
    }
}

/// Cache-first activation: STAGED → health gate → ACTIVE, retaining PREVIOUS_GOOD.
@MainActor
final class ModuleActivationController {
    let store: ModuleArtifactStore
    let reviews = ModulePermissionReviewStore()
    /// Test hook: force the next activation health check to fail without weakening digests.
    var failNextActivationHealth = false
    var lastRollbackReason: String?

    init(store: ModuleArtifactStore = ModuleArtifactStore()) {
        self.store = store
    }

    func active(accountID: String?, moduleId: String) -> ModuleCachedRelease? {
        guard let accountID else { return nil }
        return store.release(in: .active, accountID: accountID, moduleId: moduleId)
    }

    func stageVerified(
        accountID: String,
        moduleId: String,
        version: String,
        releaseId: String,
        frontend: Data,
        frontendSha256: String,
        mediaType: String,
        hostManifest: ModuleManifest,
        descriptor: ModuleInstallDescriptor?,
        gameArchive: Data? = nil,
        gameSha256: String? = nil,
        runtimeArchive: Data? = nil,
        runtimeSha256: String? = nil,
        moduleArchive: Data? = nil,
        modulePackageSha256: String? = nil,
        panelArchive: Data? = nil,
        panelPackageSha256: String? = nil
    ) throws {
        if let descriptor {
            if descriptor.revoked || descriptor.quarantined { throw ModuleActivationError.revoked }
            if descriptor.moduleId != moduleId { throw ModuleActivationError.untrusted }
            if let expected = descriptor.frontendSha256, expected != frontendSha256 {
                throw ModuleActivationError.digestMismatch("frontend")
            }
        }
        let digest = SHA256.hash(data: frontend).map { String(format: "%02x", $0) }.joined()
        guard digest == frontendSha256 else { throw ModuleActivationError.digestMismatch("frontend") }
        let correctedManifest: ModuleManifest
        if mediaType == RNContributionPackage.mediaType {
            // One full Metro plain-JS bundle (docs/architecture/
            // rn-host-v1.md section 7), never a declarative document and
            // never an archive alongside it. The manifest is the
            // authority on identity and collections because a bundle
            // declares neither; its entry is not a component name -- the
            // host always mounts ModulaContributionRoot. Execution is
            // still policy-gated at open (RNContributionPolicy), so
            // staging bytes is not running them.
            guard hostManifest.runtime == "react-native",
                  hostManifest.id == moduleId, hostManifest.version == version,
                  gameArchive == nil, gameSha256 == nil,
                  runtimeArchive == nil, runtimeSha256 == nil,
                  moduleArchive == nil, modulePackageSha256 == nil,
                  panelArchive == nil, panelPackageSha256 == nil
            else { throw ModuleActivationError.incompatible }
            do { try RNContributionPreparer.validateBundle(data: frontend, sha256: frontendSha256) }
            catch { throw ModuleActivationError.incompatible }
            correctedManifest = hostManifest
        } else if mediaType == ProductUIDocument.mediaType {
            let productUI = try ProductUIDocument.parse(data: frontend, productId: moduleId, version: version)
            guard productUI.requiredCapabilities.allSatisfy(ModuleCapabilityBroker.hostSupports) else {
                throw ModuleActivationError.incompatible
            }
            // The verified frontend is the authority on its record types. Callers
            // may hand in a synthesised host manifest; persisting its generic
            // collection would send fallback bindings and writes to the wrong
            // collection for the whole life of the cached release.
            correctedManifest = ModuleManifest(
                id: hostManifest.id, name: hostManifest.name, version: hostManifest.version,
                runtime: hostManifest.runtime, entry: hostManifest.entry,
                permissions: hostManifest.permissions,
                minHostVersion: hostManifest.minHostVersion,
                minBridgeVersion: hostManifest.minBridgeVersion,
                collections: productUI.activationCollections(fallback: hostManifest.collections)
            )
        } else {
            // Unknown media types are refused, never guessed from bytes.
            throw ModuleActivationError.incompatible
        }
        let game: WebGamePackage?
        if let gameArchive, let gameSha256 {
            game = try WebGamePackage(archive: gameArchive, expectedSha256: gameSha256)
        } else if gameArchive == nil && gameSha256 == nil {
            game = nil
        } else {
            throw WebGamePackageError.invalid("missing archive or digest")
        }
        let modulePackage: ModuleContentPackage?
        if let moduleArchive, let modulePackageSha256 {
            modulePackage = try ModuleContentPackage(
                archive: moduleArchive, expectedSha256: modulePackageSha256
            )
            guard modulePackage?.frontend == frontend else {
                throw ModuleActivationError.digestMismatch("module package frontend")
            }
        } else if moduleArchive == nil && modulePackageSha256 == nil {
            modulePackage = nil
        } else {
            throw WebGamePackageError.invalid("missing module archive or digest")
        }
        let panelPackage: PanelContentPackage?
        if let panelArchive, let panelPackageSha256 {
            panelPackage = try PanelContentPackage(archive: panelArchive, expectedSha256: panelPackageSha256)
            guard panelPackage?.frontend == frontend else {
                throw ModuleActivationError.digestMismatch("panel package frontend")
            }
        } else if panelArchive == nil && panelPackageSha256 == nil {
            panelPackage = nil
        } else {
            throw WebGamePackageError.invalid("missing panel archive or digest")
        }
        guard [game != nil, modulePackage != nil, panelPackage != nil].filter({ $0 }).count <= 1 else {
            throw ModuleActivationError.incompatible
        }
        // Keep the runtime pinned from verification until the durable STAGED
        // release metadata becomes visible to the reclaimer.
        let runtimePin = runtimeSha256.map(WebRuntimeSessionPin.init)
        if let runtimeSha256, game != nil {
            let shared = SharedWebRuntimeStore(moduleCacheRoot: store.root)
            if let runtimeArchive {
                let runtime = try WebRuntimePackage(archive: runtimeArchive, expectedSha256: runtimeSha256)
                try shared.installVerified(runtime)
            } else {
                _ = try shared.verifiedEngine(sha256: runtimeSha256)
            }
        } else if runtimeArchive != nil || runtimeSha256 != nil {
            throw WebGamePackageError.invalid("missing runtime digest or game")
        }
        try withExtendedLifetime(runtimePin) {
            try store.stage(
                accountID: accountID, moduleId: moduleId, version: version, releaseId: releaseId,
                frontend: frontend, frontendSha256: frontendSha256, mediaType: mediaType,
                hostManifest: correctedManifest, descriptor: descriptor, game: game,
                runtimeSha256: runtimeSha256, modulePackage: modulePackage, panelPackage: panelPackage
            )
        }
    }

    func activate(accountID: String, moduleId: String) throws -> ModuleCachedRelease {
        if let staged = store.release(in: .staged, accountID: accountID, moduleId: moduleId) {
            do {
                let data = try store.frontendData(for: staged)
                if staged.frontendMediaType == RNContributionPackage.mediaType {
                    guard staged.hostManifest.runtime == "react-native",
                          staged.hostManifest.id == staged.moduleId,
                          staged.hostManifest.version == staged.version,
                          staged.gameSha256 == nil, staged.runtimeSha256 == nil,
                          staged.modulePackageSha256 == nil, staged.panelPackageSha256 == nil
                    else { throw ModuleActivationError.incompatible }
                    do { try RNContributionPreparer.validateBundle(data: data, sha256: staged.frontendSha256) }
                    catch { throw ModuleActivationError.incompatible }
                } else if staged.frontendMediaType == ProductUIDocument.mediaType {
                    _ = try ProductUIDocument.parse(data: data, productId: staged.moduleId, version: staged.version)
                    if staged.gameSha256 != nil { _ = try store.verifiedGameEntry(for: staged) }
                    if staged.modulePackageSha256 != nil { _ = try store.verifiedModuleFrontend(for: staged) }
                    if staged.panelPackageSha256 != nil { _ = try store.verifiedPanelFrontend(for: staged) }
                } else {
                    throw ModuleActivationError.incompatible
                }
            } catch {
                recordAudit(accountID: accountID, moduleId: moduleId, reason: "digest-rejected")
                throw error
            }
        }
        let release: ModuleCachedRelease
        do {
            release = try store.activateStaged(accountID: accountID, moduleId: moduleId)
        } catch {
            recordAudit(accountID: accountID, moduleId: moduleId, reason: error.localizedDescription)
            _ = try? store.rollbackToPreviousGood(accountID: accountID, moduleId: moduleId)
            throw error
        }
        if failNextActivationHealth {
            failNextActivationHealth = false
            _ = try store.rollbackToPreviousGood(accountID: accountID, moduleId: moduleId)
            recordAudit(accountID: accountID, moduleId: moduleId, reason: "activation-health")
            throw ModuleActivationError.activationHealth
        }
        return release
    }

    func recordAudit(accountID: String, moduleId: String, reason: String) {
        lastRollbackReason = reason
        var current = store.index(accountID: accountID, moduleId: moduleId)
        current.lastAuditReason = reason
        try? store.writeIndex(current)
        activationLog.error("Module activation \(reason, privacy: .public) for \(moduleId, privacy: .public)")
    }

    /// Removes a development package from this account's cache. Registry installations are not involved.
    func removeLocalModule(accountID: String, moduleId: String) throws {
        try store.removeModule(accountID: accountID, moduleId: moduleId)
        lastRollbackReason = "local-uninstalled"
    }

    func rollback(accountID: String, moduleId: String, reason: String) throws -> ModuleCachedRelease? {
        let restored = try store.rollbackToPreviousGood(accountID: accountID, moduleId: moduleId)
        recordAudit(accountID: accountID, moduleId: moduleId, reason: reason)
        return restored
    }

    /// Local verified package used by tests and the generator dogfood path.
    func installLocalPackage(
        accountID: String,
        moduleId: String,
        version: String,
        releaseId: String,
        frontend: Data,
        hostManifest: ModuleManifest,
        mediaType: String = ProductUIDocument.mediaType,
        descriptor: ModuleInstallDescriptor? = nil,
        activate: Bool = true
    ) throws -> ModuleCachedRelease {
        let digest = SHA256.hash(data: frontend).map { String(format: "%02x", $0) }.joined()
        try stageVerified(
            accountID: accountID, moduleId: moduleId, version: version, releaseId: releaseId,
            frontend: frontend, frontendSha256: digest, mediaType: mediaType,
            hostManifest: hostManifest, descriptor: descriptor
        )
        if activate { return try self.activate(accountID: accountID, moduleId: moduleId) }
        guard let staged = store.release(in: .staged, accountID: accountID, moduleId: moduleId) else {
            throw ModuleActivationError.missingStaged
        }
        return staged
    }
}
