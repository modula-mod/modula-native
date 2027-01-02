import Foundation
import CryptoKit

enum ModuleCacheSlot: String, Codable, Sendable {
    case active = "ACTIVE"
    case previousGood = "PREVIOUS_GOOD"
    case staged = "STAGED"
}

struct ModuleCachedRelease: Sendable {
    var moduleId: String
    var version: String
    var releaseId: String
    var accountID: String
    var frontendSha256: String
    var frontendMediaType: String
    var gameSha256: String?
    var runtimeSha256: String?
    var modulePackageSha256: String?
    /// A panel package digest, never overloaded onto the module field:
    /// the two categories have different verifiers and surfaces.
    var panelPackageSha256: String? = nil
    var hostManifest: ModuleManifest
    var descriptor: ModuleInstallDescriptor?
    var slot: ModuleCacheSlot
    var directory: URL
}

struct ModuleCacheIndex: Codable, Equatable, Sendable {
    var accountID: String
    var moduleId: String
    var activeReleaseId: String?
    var previousGoodReleaseId: String?
    var stagedReleaseId: String?
    var lastAuditReason: String?
    // Optional for indexes written before recovery was introduced.
    var promotionID: UUID?
}

/// Monotonic count of local installation changes (activate, roll back,
/// remove, purge). Server-fed surfaces such as the composer panel feed
/// compare it against the generation they last fetched at, so an install
/// or uninstall is visible on the next open instead of after a throttle
/// window. It carries no account or module data.
final class ModuleInstallationChanges: @unchecked Sendable {
    static let shared = ModuleInstallationChanges()
    private let lock = NSLock()
    private var value = 0
    var generation: Int { lock.lock(); defer { lock.unlock() }; return value }
    func record() { lock.lock(); value += 1; lock.unlock() }
}

/// Per-account immutable module artifact cache. No bearer token is stored with bytes.
final class ModuleArtifactStore: @unchecked Sendable {
    let root: URL
    private let fileManager: FileManager

    // Several features open independent stores on the same cache. A reader
    // must not attempt recovery partway through another store's promotion.
    private static let slotLock = NSRecursiveLock()

    private struct Promotion: Codable {
        let id: UUID
        let candidate: ModuleCacheSlot
        let hadActive: Bool
        let keepActive: Bool
        let displacedPrevious: Bool
    }

    // Only fixed slot names and the transaction's UUID are used as paths.
    // The atomic index write commits a promotion. Until then, put each
    // directory back in reverse order. Interrupted recovery can run again.
    private func recover(accountID: String, moduleId: String) throws {
        try validateScope(accountID, moduleId: moduleId)
        let base = moduleRoot(accountID: accountID, moduleId: moduleId)
        let journal = base.appendingPathComponent("promotion.json")
        guard fileManager.fileExists(atPath: journal.path) else { return }
        let plan = try JSONDecoder().decode(Promotion.self, from: Data(contentsOf: journal))
        guard plan.candidate != .active,
              !plan.keepActive || (plan.hadActive && plan.candidate == .staged),
              !plan.displacedPrevious || plan.keepActive else { throw ModuleActivationError.activationHealth }
        let indexURL = base.appendingPathComponent("index.json")
        var committed = false
        if fileManager.fileExists(atPath: indexURL.path) {
            let saved = try JSONDecoder().decode(ModuleCacheIndex.self, from: Data(contentsOf: indexURL))
            guard saved.accountID == accountID, saved.moduleId == moduleId else {
                throw ModuleActivationError.wrongAccount
            }
            committed = saved.promotionID == plan.id
        }
        let displaced = base.appendingPathComponent("DISPLACED-" + plan.id.uuidString, isDirectory: true)
        if committed {
            if fileManager.fileExists(atPath: displaced.path) { try fileManager.removeItem(at: displaced) }
        } else {
            let active = slotURL(accountID: accountID, moduleId: moduleId, slot: .active)
            let previous = slotURL(accountID: accountID, moduleId: moduleId, slot: .previousGood)
            let candidate = slotURL(accountID: accountID, moduleId: moduleId, slot: plan.candidate)
            if !fileManager.fileExists(atPath: candidate.path) {
                try fileManager.moveItem(at: active, to: candidate)
            }
            if plan.hadActive, !fileManager.fileExists(atPath: active.path) {
                try fileManager.moveItem(at: plan.keepActive ? previous : displaced, to: active)
            }
            if plan.displacedPrevious, !fileManager.fileExists(atPath: previous.path) {
                try fileManager.moveItem(at: displaced, to: previous)
            }
        }
        try fileManager.removeItem(at: journal)
    }

    init(root: URL? = nil, fileManager: FileManager = .default) {
        self.fileManager = fileManager
        if let root {
            self.root = root
        } else {
            let base = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? fileManager.temporaryDirectory
            self.root = base.appendingPathComponent("Modula/ModuleCache", isDirectory: true)
        }
    }

    func moduleRoot(accountID: String, moduleId: String) -> URL {
        root.appendingPathComponent(safe(accountID), isDirectory: true)
            .appendingPathComponent(safe(moduleId), isDirectory: true)
    }

    func slotURL(accountID: String, moduleId: String, slot: ModuleCacheSlot) -> URL {
        moduleRoot(accountID: accountID, moduleId: moduleId)
            .appendingPathComponent(slot.rawValue, isDirectory: true)
    }

    /// Module directory names in one account's cache, and only that
    /// account's. Callers read each release back through `release(in:)`
    /// and judge it there; a directory name alone proves nothing.
    func cachedModuleIDs(accountID: String) -> [String] {
        guard (try? validateScope(accountID)) != nil else { return [] }
        let directory = root.appendingPathComponent(safe(accountID), isDirectory: true)
        let items = (try? fileManager.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
        return items
            .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            .map(\.lastPathComponent)
            .sorted()
    }

    func index(accountID: String, moduleId: String) -> ModuleCacheIndex {
        Self.slotLock.lock()
        defer { Self.slotLock.unlock() }
        guard (try? recover(accountID: accountID, moduleId: moduleId)) != nil else {
            return ModuleCacheIndex(accountID: accountID, moduleId: moduleId)
        }
        let url = moduleRoot(accountID: accountID, moduleId: moduleId).appendingPathComponent("index.json")
        guard let data = try? Data(contentsOf: url),
              let index = try? JSONDecoder().decode(ModuleCacheIndex.self, from: data),
              index.accountID == accountID, index.moduleId == moduleId else {
            return ModuleCacheIndex(accountID: accountID, moduleId: moduleId)
        }
        return index
    }

    func writeIndex(_ index: ModuleCacheIndex) throws {
        Self.slotLock.lock()
        defer { Self.slotLock.unlock() }
        try recover(accountID: index.accountID, moduleId: index.moduleId)
        try saveIndex(index)
    }

    private func saveIndex(_ index: ModuleCacheIndex) throws {
        let directory = moduleRoot(accountID: index.accountID, moduleId: index.moduleId)
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(index)
        try atomicWrite(data, to: directory.appendingPathComponent("index.json"))
    }

    func release(in slot: ModuleCacheSlot, accountID: String, moduleId: String) -> ModuleCachedRelease? {
        Self.slotLock.lock()
        defer { Self.slotLock.unlock() }
        guard (try? recover(accountID: accountID, moduleId: moduleId)) != nil else { return nil }
        return readRelease(in: slot, accountID: accountID, moduleId: moduleId)
    }

    private func readRelease(in slot: ModuleCacheSlot, accountID: String, moduleId: String) -> ModuleCachedRelease? {
        let directory = slotURL(accountID: accountID, moduleId: moduleId, slot: slot)
        let metaURL = directory.appendingPathComponent("release.json")
        guard let data = try? Data(contentsOf: metaURL),
              let json = try? JSONDecoder().decode(JSONValue.self, from: data),
              json["moduleId"]?.string == moduleId,
              let version = json["version"]?.string,
              let releaseId = json["releaseId"]?.string,
              let frontendSha256 = json["frontendSha256"]?.string,
              let mediaType = json["frontendMediaType"]?.string,
              let manifestJSON = json["hostManifest"],
              let manifestData = try? JSONEncoder().encode(manifestJSON),
              let manifest = try? JSONDecoder().decode(ModuleManifest.self, from: manifestData),
              manifest.id == moduleId, manifest.version == version
        else { return nil }
        var descriptor: ModuleInstallDescriptor?
        if let raw = json["descriptor"] {
            descriptor = ModuleInstallDescriptor(json: raw)
        }
        return ModuleCachedRelease(
            moduleId: moduleId, version: version, releaseId: releaseId, accountID: accountID,
            frontendSha256: frontendSha256, frontendMediaType: mediaType,
            gameSha256: json["gameSha256"]?.string, runtimeSha256: json["runtimeSha256"]?.string,
            modulePackageSha256: json["modulePackageSha256"]?.string,
            panelPackageSha256: json["panelPackageSha256"]?.string, hostManifest: manifest,
            descriptor: descriptor, slot: slot, directory: directory
        )
    }

    func frontendData(for release: ModuleCachedRelease) throws -> Data {
        let url = release.directory.appendingPathComponent("frontend.manifest.json")
        let data = try Data(contentsOf: url)
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard digest == release.frontendSha256 else {
            throw ModuleActivationError.digestMismatch("frontend")
        }
        if release.modulePackageSha256 != nil {
            guard try verifiedModuleFrontend(for: release) == data else {
                throw ModuleActivationError.digestMismatch("module package frontend")
            }
        }
        if release.panelPackageSha256 != nil {
            guard try verifiedPanelFrontend(for: release) == data else {
                throw ModuleActivationError.digestMismatch("panel package frontend")
            }
        }
        return data
    }

    /// Writes verified bytes into STAGED. Never writes into ACTIVE in place.
    func stage(accountID: String, moduleId: String, version: String, releaseId: String,
               frontend: Data, frontendSha256: String, mediaType: String,
               hostManifest: ModuleManifest, descriptor: ModuleInstallDescriptor?,
               game: WebGamePackage? = nil, runtimeSha256: String? = nil,
               modulePackage: ModuleContentPackage? = nil,
               panelPackage: PanelContentPackage? = nil) throws {
        guard hostManifest.id == moduleId, hostManifest.version == version else {
            throw ModuleActivationError.incompatible
        }
        let expected = SHA256.hash(data: frontend).map { String(format: "%02x", $0) }.joined()
        guard expected == frontendSha256 else { throw ModuleActivationError.digestMismatch("frontend") }
        // A full Metro bundle is code, not paths: its module map carries
        // thousands of "../" strings (2,144 lines in the app's own
        // bundle), and the host writes it to one host-owned filename.
        // The traversal scan stays for declarative frontends, whose
        // strings really can name resources.
        if mediaType != RNContributionPackage.mediaType,
           let traversal = Self.unsafePath(in: frontend) {
            throw ModuleActivationError.pathTraversal(traversal)
        }
        guard [game != nil, modulePackage != nil, panelPackage != nil].filter({ $0 }).count <= 1 else {
            throw ModuleActivationError.incompatible
        }
        if let modulePackage, modulePackage.frontend != frontend {
            throw ModuleActivationError.digestMismatch("module package frontend")
        }
        if let panelPackage, panelPackage.frontend != frontend {
            throw ModuleActivationError.digestMismatch("panel package frontend")
        }
        Self.slotLock.lock()
        defer { Self.slotLock.unlock() }
        try recover(accountID: accountID, moduleId: moduleId)
        let staged = slotURL(accountID: accountID, moduleId: moduleId, slot: .staged)
        if fileManager.fileExists(atPath: staged.path) {
            try fileManager.removeItem(at: staged)
        }
        let staging = staged.appendingPathExtension("partial")
        if fileManager.fileExists(atPath: staging.path) { try fileManager.removeItem(at: staging) }
        try fileManager.createDirectory(at: staging, withIntermediateDirectories: true)
        try atomicWrite(frontend, to: staging.appendingPathComponent("frontend.manifest.json"))
        if let game {
            try atomicWrite(game.archive, to: staging.appendingPathComponent("game.tgz"))
            _ = try game.install(in: staging.appendingPathComponent("Game", isDirectory: true))
        }
        if let modulePackage {
            try atomicWrite(modulePackage.archive, to: staging.appendingPathComponent("module-content.tgz"))
            _ = try modulePackage.install(in: staging.appendingPathComponent("ModulePackage", isDirectory: true))
        }
        if let panelPackage {
            try atomicWrite(panelPackage.archive, to: staging.appendingPathComponent("panel-content.tgz"))
            _ = try panelPackage.install(in: staging.appendingPathComponent("PanelPackage", isDirectory: true))
        }
        var meta: [String: JSONValue] = [
            "moduleId": .string(moduleId),
            "version": .string(version),
            "releaseId": .string(releaseId),
            "frontendSha256": .string(frontendSha256),
            "frontendMediaType": .string(mediaType),
            "hostManifest": try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(hostManifest)),
        ]
        if let descriptor { meta["descriptor"] = descriptor.raw }
        if let game { meta["gameSha256"] = .string(game.sha256) }
        if let runtimeSha256 { meta["runtimeSha256"] = .string(runtimeSha256) }
        if let modulePackage { meta["modulePackageSha256"] = .string(modulePackage.sha256) }
        if let panelPackage { meta["panelPackageSha256"] = .string(panelPackage.sha256) }
        try atomicWrite(JSONEncoder().encode(JSONValue.object(meta)), to: staging.appendingPathComponent("release.json"))
        try fileManager.moveItem(at: staging, to: staged)
        var current = index(accountID: accountID, moduleId: moduleId)
        current.stagedReleaseId = releaseId
        try writeIndex(current)
    }

    func verifiedGameEntry(for release: ModuleCachedRelease) throws -> URL {
        guard let digest = release.gameSha256 else { throw WebGamePackageError.invalid("game metadata") }
        if let runtimeSha256 = release.runtimeSha256 {
            _ = try SharedWebRuntimeStore(moduleCacheRoot: root).verifiedEngine(sha256: runtimeSha256)
        }
        let archive = try Data(contentsOf: release.directory.appendingPathComponent("game.tgz"))
        let trusted = try WebGamePackage(archive: archive, expectedSha256: digest)
        return try WebGamePackage.verifyInstalled(
            at: release.directory.appendingPathComponent("Game/\(digest)", isDirectory: true),
            expectedSha256: digest, trustedFiles: trusted.files
        )
    }

    /// Resolves one declared frontend resource from the verified installed
    /// package (B-D1). The whole package is re-validated first (archive
    /// digest + every installed member digest, via verifiedModuleFrontend),
    /// then the resource bytes must match the SHA-256 the frontend manifest
    /// itself declared for them. Any mismatch fails closed.
    func verifiedResourceData(for release: ModuleCachedRelease, resource: ProductUIResource) throws -> Data {
        guard let packageSha256 = release.modulePackageSha256 ?? release.panelPackageSha256 else {
            throw WebGamePackageError.invalid("module package metadata")
        }
        let isPanel = release.modulePackageSha256 == nil
        _ = try isPanel ? verifiedPanelFrontend(for: release) : verifiedModuleFrontend(for: release)
        let components = resource.path.split(separator: "/")
        guard !resource.path.hasPrefix("/"), !resource.path.contains("\\"),
              !components.isEmpty, components.allSatisfy({ $0 != ".." && $0 != "." }) else {
            throw WebGamePackageError.invalid("frontend resource path")
        }
        let url = release.directory
            .appendingPathComponent(isPanel ? "PanelPackage" : "ModulePackage", isDirectory: true)
            .appendingPathComponent(packageSha256, isDirectory: true)
            .appendingPathComponent(resource.path)
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true else {
            throw WebGamePackageError.invalid("frontend resource type")
        }
        let data = try Data(contentsOf: url)
        guard WebGamePackage.digest(data) == resource.sha256 else {
            throw ModuleActivationError.digestMismatch("frontend resource")
        }
        return data
    }

    func verifiedModuleFrontend(for release: ModuleCachedRelease) throws -> Data {
        guard let digest = release.modulePackageSha256 else {
            throw WebGamePackageError.invalid("module package metadata")
        }
        return try ModuleContentPackage.verifyInstalled(
            at: release.directory.appendingPathComponent("ModulePackage/\(digest)", isDirectory: true),
            archiveURL: release.directory.appendingPathComponent("module-content.tgz"),
            expectedSha256: digest
        )
    }

    func verifiedPanelFrontend(for release: ModuleCachedRelease) throws -> Data {
        guard let digest = release.panelPackageSha256 else {
            throw WebGamePackageError.invalid("panel package metadata")
        }
        return try PanelContentPackage.verifyInstalled(
            at: release.directory.appendingPathComponent("PanelPackage/\(digest)", isDirectory: true),
            archiveURL: release.directory.appendingPathComponent("panel-content.tgz"),
            expectedSha256: digest
        )
    }

    #if DEBUG
    /// Writes STAGED bytes whose declared digest does not match. Release builds cannot do this.
    func stageDeclaredDigestMismatch(
        accountID: String, moduleId: String, version: String, releaseId: String,
        frontend: Data, declaredSha256: String, hostManifest: ModuleManifest
    ) throws {
        if let traversal = Self.unsafePath(in: frontend) { throw ModuleActivationError.pathTraversal(traversal) }
        Self.slotLock.lock()
        defer { Self.slotLock.unlock() }
        try recover(accountID: accountID, moduleId: moduleId)
        let staged = slotURL(accountID: accountID, moduleId: moduleId, slot: .staged)
        if fileManager.fileExists(atPath: staged.path) { try fileManager.removeItem(at: staged) }
        try fileManager.createDirectory(at: staged, withIntermediateDirectories: true)
        try atomicWrite(frontend, to: staged.appendingPathComponent("frontend.manifest.json"))
        let meta: [String: JSONValue] = [
            "moduleId": .string(moduleId),
            "version": .string(version),
            "releaseId": .string(releaseId),
            "frontendSha256": .string(declaredSha256),
            "frontendMediaType": .string(ProductUIDocument.mediaType),
            "hostManifest": try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(hostManifest)),
        ]
        try atomicWrite(JSONEncoder().encode(JSONValue.object(meta)), to: staged.appendingPathComponent("release.json"))
        var current = index(accountID: accountID, moduleId: moduleId)
        current.stagedReleaseId = releaseId
        try writeIndex(current)
    }
    #endif

    /// ACTIVE ← STAGED. An absent or unreadable candidate must never move ACTIVE.
    func activateStaged(accountID: String, moduleId: String,
                        validating validate: (ModuleCachedRelease) throws -> Void) throws -> ModuleCachedRelease {
        Self.slotLock.lock()
        defer { Self.slotLock.unlock() }
        try recover(accountID: accountID, moduleId: moduleId)
        guard let staged = release(in: .staged, accountID: accountID, moduleId: moduleId) else {
            throw ModuleActivationError.missingStaged
        }
        try validate(staged)
        return try promote(staged)
    }

    @discardableResult
    func rollbackToPreviousGood(accountID: String, moduleId: String) throws -> ModuleCachedRelease? {
        Self.slotLock.lock()
        defer { Self.slotLock.unlock() }
        try recover(accountID: accountID, moduleId: moduleId)
        let path = slotURL(accountID: accountID, moduleId: moduleId, slot: .previousGood)
        guard fileManager.fileExists(atPath: path.path) else { return nil }
        guard let previous = release(in: .previousGood, accountID: accountID, moduleId: moduleId) else {
            throw ModuleActivationError.activationHealth
        }
        try verifyCachedBytes(previous)
        return try promote(previous)
    }

    private func verifyCachedBytes(_ release: ModuleCachedRelease) throws {
        _ = try frontendData(for: release)
        if release.gameSha256 != nil { _ = try verifiedGameEntry(for: release) }
    }

    /// Caller holds slotLock from validation through commit.
    private func promote(_ candidate: ModuleCachedRelease) throws -> ModuleCachedRelease {
        let accountID = candidate.accountID
        let moduleId = candidate.moduleId
        let root = moduleRoot(accountID: accountID, moduleId: moduleId)
        guard !WebGameSessionPins.shared.contains(root) else { throw ModuleActivationError.activeSession }
        let active = slotURL(accountID: accountID, moduleId: moduleId, slot: .active)
        let previous = slotURL(accountID: accountID, moduleId: moduleId, slot: .previousGood)
        let installing = candidate.slot == .staged
        // An interrupted download or damaged cache can still have readable
        // metadata. Preserve the last working fallback in that case.
        var keepActive = false
        if installing, let old = release(in: .active, accountID: accountID, moduleId: moduleId) {
            keepActive = (try? verifyCachedBytes(old)) != nil
        }
        var current = index(accountID: accountID, moduleId: moduleId)
        let plan = Promotion(id: UUID(), candidate: candidate.slot,
                             hadActive: fileManager.fileExists(atPath: active.path), keepActive: keepActive,
                             displacedPrevious: keepActive && fileManager.fileExists(atPath: previous.path))
        let displaced = root.appendingPathComponent("DISPLACED-" + plan.id.uuidString, isDirectory: true)
        let journal = root.appendingPathComponent("promotion.json")
        let indexURL = root.appendingPathComponent("index.json")
        // A malformed index cannot safely distinguish a commit from an interruption.
        if fileManager.fileExists(atPath: indexURL.path) {
            let saved = try JSONDecoder().decode(ModuleCacheIndex.self, from: Data(contentsOf: indexURL))
            guard saved == current else { throw ModuleActivationError.activationHealth }
        }
        try atomicWrite(JSONEncoder().encode(plan), to: journal)
        do {
            if plan.displacedPrevious { try fileManager.moveItem(at: previous, to: displaced) }
            if plan.hadActive { try fileManager.moveItem(at: active, to: keepActive ? previous : displaced) }
            try fileManager.moveItem(at: candidate.directory, to: active)
            guard let promoted = readRelease(in: .active, accountID: accountID, moduleId: moduleId),
                  promoted.releaseId == candidate.releaseId,
                  promoted.frontendSha256 == candidate.frontendSha256 else {
                throw ModuleActivationError.activationHealth
            }
            current.activeReleaseId = promoted.releaseId
            current.previousGoodReleaseId = readRelease(in: .previousGood, accountID: accountID, moduleId: moduleId)?.releaseId
            if installing { current.stagedReleaseId = nil }
            current.promotionID = plan.id
            try saveIndex(current)
            ModuleInstallationChanges.shared.record()
            // Index committed. A cleanup interruption is retried on next access.
            try? recover(accountID: accountID, moduleId: moduleId)
            return promoted
        } catch {
            try recover(accountID: accountID, moduleId: moduleId)
            throw error
        }
    }

    /// Drops one account's cached releases for a module. Does not touch any other module or account.
    func removeModule(accountID: String, moduleId: String) throws {
        try validateScope(accountID, moduleId: moduleId)
        Self.slotLock.lock()
        defer { Self.slotLock.unlock() }
        let directory = moduleRoot(accountID: accountID, moduleId: moduleId)
        guard fileManager.fileExists(atPath: directory.path) else {
            // The server installation may still have just been removed even
            // when no bytes were cached; server-fed panels must refetch.
            // Settings and a prepared bundle can outlive the directory, so
            // they go too.
            RNContributionSettingsStore.remove(accountID: accountID, moduleID: moduleId)
            RNContributionPreparer.removePrepared(moduleID: moduleId)
            ModuleInstallationChanges.shared.record()
            return
        }
        if WebGameSessionPins.shared.contains(directory) { throw ModuleActivationError.activeSession }
        try fileManager.removeItem(at: directory)
        RNContributionSettingsStore.remove(accountID: accountID, moduleID: moduleId)
        RNContributionPreparer.removePrepared(moduleID: moduleId)
        ModuleInstallationChanges.shared.record()
    }

    func purgeAccount(_ accountID: String) throws {
        try validateScope(accountID)
        Self.slotLock.lock()
        defer { Self.slotLock.unlock() }
        let url = root.appendingPathComponent(safe(accountID), isDirectory: true)
        if fileManager.fileExists(atPath: url.path) { try fileManager.removeItem(at: url) }
        RNContributionSettingsStore.purgeAccount(accountID)
        // Prepared bundles are digest-pathed, not account-scoped, so the
        // whole cache goes: one identity's code never sits ready for the
        // next, and re-preparing is cheap.
        RNContributionPreparer.clearPrepared()
        ModuleInstallationChanges.shared.record()
    }

    /// Drops EVERY account's cached releases (account change: one identity
    /// per device, so no departed account's bundle directory may remain).
    /// Mirrors `purgeAccount`'s semantics per child directory — no
    /// WebGameSessionPins guard, exactly as `purgeAccount` has none; runtime
    /// sessions are revoked on every account-change route before this runs.
    /// `SharedWebRuntimes` is shared device-level runtime bytes, not an
    /// account directory, and is left in place.
    func purgeAllAccounts() throws {
        Self.slotLock.lock()
        defer { Self.slotLock.unlock() }
        // No early return on a missing cache root: settings and prepared
        // bundles live elsewhere and must go on an identity switch even
        // when no release was ever cached.
        if fileManager.fileExists(atPath: root.path) {
            for item in try fileManager.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) {
                if item.lastPathComponent == "SharedWebRuntimes" { continue }
                try fileManager.removeItem(at: item)
            }
        }
        RNContributionSettingsStore.purgeAll()
        RNContributionPreparer.clearPrepared()
    }

    private func atomicWrite(_ data: Data, to url: URL) throws {
        try data.write(to: url, options: .atomic)
    }

    // Reject empty scopes and aliases before file access. In particular,
    // a missing identity cannot resolve to the entire cache or shared runtimes.
    private func validateScope(_ accountID: String, moduleId: String? = nil) throws {
        func valid(_ value: String) -> Bool {
            !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && value != "." && value == safe(value) && !value.contains("\\") && !value.contains("\0")
        }
        guard valid(accountID), accountID.lowercased() != "sharedwebruntimes" else {
            throw ModuleActivationError.wrongAccount
        }
        if let moduleId, !valid(moduleId) { throw ModuleActivationError.incompatible }
    }

    private func safe(_ value: String) -> String {
        value.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "..", with: "_")
    }

    static func unsafePath(in data: Data) -> String? {
        guard let text = String(data: data, encoding: .utf8) else { return nil }
        if text.contains("../") || text.contains("..\\") { return ".." }
        return nil
    }
}

/// Shared immutable runtime bytes live inside the existing module cache. Ownership
/// is derived from durable STAGED/ACTIVE/PREVIOUS_GOOD release pointers, so a
/// force quit between an update and a cleanup cannot erase rollback bytes.
final class SharedWebRuntimeStore {
    let moduleCacheRoot: URL
    private let manager: FileManager
    private var runtimesRoot: URL { moduleCacheRoot.appendingPathComponent("SharedWebRuntimes", isDirectory: true) }

    init(moduleCacheRoot: URL, fileManager: FileManager = .default) {
        self.moduleCacheRoot = moduleCacheRoot
        manager = fileManager
    }

    func installVerified(_ package: WebRuntimePackage) throws {
        let destination = runtimesRoot.appendingPathComponent(package.sha256, isDirectory: true)
        if manager.fileExists(atPath: destination.path) {
            if (try? verifiedEngine(sha256: package.sha256)) != nil { return }
        }
        try manager.createDirectory(at: runtimesRoot, withIntermediateDirectories: true)
        let partial = runtimesRoot.appendingPathComponent("\(package.sha256).partial-\(UUID().uuidString)", isDirectory: true)
        try manager.createDirectory(at: partial, withIntermediateDirectories: true)
        do {
            try package.archive.write(to: partial.appendingPathComponent("artifact.tgz"), options: .atomic)
            try package.engine.write(to: partial.appendingPathComponent("engine.mjs"), options: .atomic)
            if manager.fileExists(atPath: destination.path) {
                let quarantined = runtimesRoot.appendingPathComponent("\(package.sha256).corrupt-\(UUID().uuidString)")
                try manager.moveItem(at: destination, to: quarantined)
                do {
                    try manager.moveItem(at: partial, to: destination)
                    try? manager.removeItem(at: quarantined)
                } catch {
                    if !manager.fileExists(atPath: destination.path) { try? manager.moveItem(at: quarantined, to: destination) }
                    throw error
                }
            } else {
                try manager.moveItem(at: partial, to: destination)
            }
        } catch {
            try? manager.removeItem(at: partial)
            if manager.fileExists(atPath: destination.path) {
                _ = try verifiedEngine(sha256: package.sha256)
                return
            }
            throw error
        }
    }

    func verifiedEngine(sha256: String) throws -> Data {
        guard InstallDescriptorVerifier.isHex64(sha256) else { throw WebGamePackageError.invalid("runtime digest") }
        let directory = runtimesRoot.appendingPathComponent(sha256, isDirectory: true)
        let directoryValues = try directory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard directoryValues.isDirectory == true, directoryValues.isSymbolicLink != true else {
            throw WebGamePackageError.invalid("runtime directory")
        }
        let members = try manager.contentsOfDirectory(atPath: directory.path)
        guard Set(members) == Set(["artifact.tgz", "engine.mjs"]) else { throw WebGamePackageError.invalid("runtime members") }
        for name in members {
            let values = try directory.appendingPathComponent(name).resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            guard values.isRegularFile == true, values.isSymbolicLink != true else {
                throw WebGamePackageError.invalid("runtime member type")
            }
        }
        let archive = try Data(contentsOf: directory.appendingPathComponent("artifact.tgz"))
        let package = try WebRuntimePackage(archive: archive, expectedSha256: sha256)
        guard try Data(contentsOf: directory.appendingPathComponent("engine.mjs")) == package.engine else {
            throw WebGamePackageError.invalid("installed runtime digest")
        }
        return package.engine
    }

    func installedDigests() -> [String] {
        (try? manager.contentsOfDirectory(atPath: runtimesRoot.path))?.filter(InstallDescriptorVerifier.isHex64).sorted() ?? []
    }

    /// Durable ownership is recovered from release slots rather than a mutable
    /// reference count. Callers add running-session and in-progress pins.
    func protectedDigests(additionalPins: Set<String> = []) -> Set<String> {
        var protected = additionalPins.union(WebRuntimeSessionPins.shared.digests)
        guard let accounts = try? manager.contentsOfDirectory(at: moduleCacheRoot, includingPropertiesForKeys: [.isDirectoryKey]) else { return protected }
        for account in accounts where account.lastPathComponent != "SharedWebRuntimes" {
            guard let modules = try? manager.contentsOfDirectory(at: account, includingPropertiesForKeys: [.isDirectoryKey]) else { continue }
            for module in modules {
                for slot in [ModuleCacheSlot.active, .staged, .previousGood] {
                    let slotRoot = module.appendingPathComponent(slot.rawValue)
                    guard manager.fileExists(atPath: slotRoot.path) else { continue }
                    let meta = slotRoot.appendingPathComponent("release.json")
                    guard let data = try? Data(contentsOf: meta),
                          let json = try? JSONDecoder().decode(JSONValue.self, from: data) else {
                        // An interrupted or corrupt active/rollback slot must
                        // never make a dependency appear unowned.
                        return protected.union(installedDigests())
                    }
                    if let digest = json["runtimeSha256"]?.string {
                        guard InstallDescriptorVerifier.isHex64(digest) else {
                            return protected.union(installedDigests())
                        }
                        protected.insert(digest)
                    }
                }
            }
        }
        return protected
    }

    @discardableResult
    func reclaimUnused(additionalPins: Set<String> = []) throws -> [String] {
        let protected = protectedDigests(additionalPins: additionalPins)
        var removed: [String] = []
        for digest in installedDigests() where !protected.contains(digest) {
            try manager.removeItem(at: runtimesRoot.appendingPathComponent(digest, isDirectory: true))
            removed.append(digest)
        }
        return removed
    }
}

/// The scheme handler retains a lease for each live WKWebView. Reclamation
/// consults these process-local leases in addition to the durable release slots.
final class WebRuntimeSessionPin {
    let digest: String
    init(_ digest: String) {
        self.digest = digest
        WebRuntimeSessionPins.shared.acquire(digest)
    }
    deinit { WebRuntimeSessionPins.shared.release(digest) }
}

final class WebRuntimeSessionPins: @unchecked Sendable {
    static let shared = WebRuntimeSessionPins()
    private let lock = NSLock()
    private var counts: [String: Int] = [:]

    var digests: Set<String> {
        lock.lock(); defer { lock.unlock() }
        return Set(counts.keys)
    }

    func acquire(_ digest: String) {
        lock.lock(); defer { lock.unlock() }
        counts[digest, default: 0] += 1
    }

    func release(_ digest: String) {
        lock.lock(); defer { lock.unlock() }
        let remaining = (counts[digest] ?? 1) - 1
        if remaining <= 0 { counts.removeValue(forKey: digest) }
        else { counts[digest] = remaining }
    }
}

final class WebGameSessionPin {
    let moduleRoot: URL
    init(_ moduleRoot: URL) {
        self.moduleRoot = moduleRoot
        WebGameSessionPins.shared.acquire(moduleRoot)
    }
    deinit { WebGameSessionPins.shared.release(moduleRoot) }
}

final class WebGameSessionPins: @unchecked Sendable {
    static let shared = WebGameSessionPins()
    private let lock = NSLock()
    private var counts: [String: Int] = [:]
    func acquire(_ root: URL) {
        lock.lock(); defer { lock.unlock() }
        counts[root.standardizedFileURL.path, default: 0] += 1
    }
    func release(_ root: URL) {
        lock.lock(); defer { lock.unlock() }
        let key = root.standardizedFileURL.path
        let count = (counts[key] ?? 1) - 1
        if count <= 0 { counts.removeValue(forKey: key) }
        else { counts[key] = count }
    }
    func contains(_ root: URL) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return counts[root.standardizedFileURL.path] != nil
    }
}

enum ModuleActivationError: Error, Equatable, LocalizedError {
    case digestMismatch(String)
    case missingStaged
    case activationHealth
    case pathTraversal(String)
    case untrusted
    case revoked
    case incompatible
    case permissionReviewRequired
    case wrongAccount
    case activeSession

    var errorDescription: String? {
        switch self {
        case .digestMismatch(let field): "The \(field) digest did not match the verified release."
        case .missingStaged: "There is no staged module release to activate."
        case .activationHealth: "The staged release failed its activation health check."
        case .pathTraversal: "The module package contained an unsafe path."
        case .untrusted: "This release is not trusted."
        case .revoked: "This release has been revoked."
        case .incompatible: "This module is not compatible with this version of modula."
        case .permissionReviewRequired: "This release needs a permission review before it can open."
        case .wrongAccount: "This cached module belongs to another account."
        case .activeSession: "Close the running game before changing its download."
        }
    }
}
