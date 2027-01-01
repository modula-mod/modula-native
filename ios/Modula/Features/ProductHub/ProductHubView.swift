import SwiftUI
import Observation
import CryptoKit
import UIKit

private enum PackagePlanningError: LocalizedError {
    case insufficientStorage
    case storageUnavailable

    var errorDescription: String? {
        switch self {
        case .insufficientStorage: "There isn’t enough free space for this download and its installed files."
        case .storageUnavailable: "Available device storage could not be measured. Try again."
        }
    }
}

/// How long an online eligibility outcome may be reused (Andrei,
/// 2026-12-12: revoked should mean revoked). The cache used to live for
/// the whole session, so a server-side revocation of the active release
/// was not noticed until a version/install change or a relaunch. Now an
/// outcome older than this is re-checked against the registry on the
/// next catalogue load; a failed re-check leaves the release ineligible
/// (fail-closed), and offline launch still uses only the previously
/// verified account-scoped bytes, as before.
enum ModuleEligibilityFreshness {
    static let maxAge: TimeInterval = 15 * 60
    static func isFresh(checkedAt: Date, now: Date = Date()) -> Bool {
        let age = now.timeIntervalSince(checkedAt)
        return age >= 0 && age < maxAge
    }
}

@MainActor @Observable
final class ProductHubStore {
    private let client: GreenfieldClient
    var activation: ModuleActivationController?
    /// The one Appearance authority, supplied by AppEnvironment. Theme
    /// installs and revocations go through it; without it a theme plan
    /// fails closed instead of writing theme bytes anywhere else.
    var appearance: AppearanceStore?
    /// Module ids whose code ships in the app, supplied by AppEnvironment
    /// from the runtime's bundled manifests. Only these may install
    /// without a signed package plan; every other product must present a
    /// plan this build can verify (see ModuleHostRuntime).
    var bundledCodeIDs: Set<String> = []
    /// Assigning a different account is itself the scope change: the previous
    /// account's in-memory data is cleared and its reviewed-grants file is
    /// deleted at the moment of assignment, before the new account's load
    /// runs. This matters because `AppEnvironment.onAccountChange` assigns
    /// the new id before it calls `resetAccountScopedStores()`.
    var accountID: String? {
        didSet {
            guard accountID != oldValue else { return }
            if let oldValue { deleteReviewedGrantsFile(for: oldValue) }
            clearAccountData()
        }
    }
    // A reset invalidates suspended work even if the same account signs back in.
    private(set) var catalogueEpoch = UUID()
    @ObservationIgnored private var pendingDeletes: [String: (key: String, binding: GreenfieldClient.AccountBinding)] = [:]

    private func session(for epoch: UUID) async throws -> GreenfieldClient.AccountBinding {
        guard let binding = await client.currentAccountBinding() else { throw APIError.unauthenticated }
        guard epoch == catalogueEpoch, accountID == nil || accountID == binding.accountID else { throw APIError.accountChanged }
        return binding
    }

    private func checkSession(_ binding: GreenfieldClient.AccountBinding, epoch: UUID) async throws {
        guard await client.isCurrent(binding), epoch == catalogueEpoch else { throw APIError.accountChanged }
    }

    private var packagePlans: [String: PackageInstallPlan] = [:]
    private(set) var products: [CatalogueProduct] = []
    /// The server offered more catalogue than could be followed (an older
    /// server's unusable cursor on a full page, or our own page cap).
    /// Said in the Hub, never passed off as the whole catalogue.
    private(set) var catalogueTruncated = false
    /// Account installations keyed by module id, including transitional states.
    private(set) var installations: [String: ModuleInstallation] = [:]
    /// Store listings (`/v1/registry/modules/:id`) fetched on demand for detail pages.
    private(set) var listings: [String: ModuleListing] = [:]
    private(set) var listingFailed: Set<String> = []
    /// Install / update / uninstall in flight from this device.
    private(set) var operations: [String: ModuleOperation] = [:]
    var lifecycleErrors: [String: String] = [:]
    /// Registry versions per module, relative to the account's installation.
    private(set) var versionLists: [String: ModuleVersionList] = [:]
    private(set) var versionsFailed: Set<String> = []
    /// Install descriptors this device verified against the registry and the server then
    /// issued byte-for-byte (version switching). The module host re-checks them before load.
    private(set) var verifiedDescriptors: [String: ModuleInstallDescriptor] = [:]
    /// Online launch eligibility is exact-release and account-scoped. Offline
    /// launches use the previously verified cache only when catalogue load fails.
    private var eligibleGameReleases: [String: String] = [:]
    /// Signed content-only modules are rechecked against the current installation
    /// descriptor whenever the catalogue is online. Offline launch uses only the
    /// previously verified account-scoped bytes.
    private var eligibleModulePackageReleases: [String: String] = [:]
    /// A PREVIOUS_GOOD game may run only while its exact signed package closure
    /// remains trusted by GreenField for this account.
    private var eligibleRollbackReleases: [String: String] = [:]
    /// Eligibility outcomes cached by (account, module, active release, installed
    /// version, rollback candidate). A hit means nothing about the installation
    /// changed since the last check, so the descriptor + package-plan round trips
    /// are skipped entirely; re-checks happen only on a version/install change.
    /// An outcome is reused only while fresh (ModuleEligibilityFreshness),
    /// so a server-side revocation is noticed within minutes, not at the
    /// next version change. The launch gate stays fail-closed — a release
    /// with no fresh outcome is not eligible.
    private struct EligibilityCacheKey: Hashable {
        var accountID: String?
        var moduleId: String
        var releaseId: String?
        var version: String?
        var rollbackReleaseId: String?
    }
    private struct EligibilityCacheValue {
        var gameReleaseId: String? = nil
        var moduleReleaseId: String? = nil
        var rollbackReleaseId: String? = nil
        var checkedAt: Date = Date()
    }
    private var eligibilityCache: [EligibilityCacheKey: EligibilityCacheValue] = [:]
    /// In-flight eligibility pass, shared so concurrent loads coalesce onto one pass.
    private var eligibilityTask: Task<Void, Never>?
    /// Set while a pass is running and another load asked for a re-check; the pass
    /// runs once more so the newer snapshot is evaluated.
    private var eligibilityRerunRequested = false
    /// Max descriptor / package-plan requests in flight during the eligibility pass.
    private static let maxEligibilityInFlight = 5
    /// One module's local eligibility inputs, snapshotted before the network pass.
    /// Only plain identifiers cross into the parallel fetch tasks; all store
    /// reads and all eligibility decisions stay on the MainActor.
    private struct EligibilityWorkItem {
        var moduleId: String
        var isGame: Bool
        var isTheme: Bool = false
        var active: ModuleCachedRelease?
        var installedVersion: String?
        var rollbackCandidate: ModuleCachedRelease?
        /// The kind-matching package digest snapshotted in phase 0 (N1):
        /// a panel's module digest, or a module's panel digest, is never
        /// the digest eligibility proves.
        var packageDigest: String? = nil
        var cacheKey: EligibilityCacheKey
    }
    /// A package-closure check the descriptor pass decided is needed.
    private struct EligibilityClosureNeed {
        var moduleId: String
        var isRollback: Bool
        var release: ModuleCachedRelease
    }
    private(set) var loading = false
    private(set) var loaded = false
    /// The installations fetch itself has actually succeeded at least
    /// once for this account. `loaded` goes true as soon as the
    /// catalogue lands, before installations are fetched, and a
    /// transient installations failure keeps the previous (possibly
    /// empty) set -- so neither can back a count. Only this can.
    /// Cleared with the account; a later transient failure keeps the
    /// last known set known rather than blinking counts away.
    private(set) var installationsLoaded = false
    var error: String?
    /// First poll delay while the server settles a lifecycle change; later polls
    /// double it (capped at 2.4 s, so a full wait is ~31 s). Tests shorten it.
    var settlePollInterval: Duration = .milliseconds(300)
    var settleAttempts = 15
    /// Override in tests. Production scans Application Support and ~/Developer/modula-dev-modules.
    var localDevRoots: [URL] = ProductHubStore.defaultLocalDevRoots()
    /// Account-scoped catalogue metadata for previously verified web games.
    /// Offline entries are rebuilt from ACTIVE cache slots before display.
    var offlineGameCatalogueRoot: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        .appendingPathComponent("Modula/OfflineGameCatalogue", isDirectory: true)
    /// Local-only versions discovered on disk, keyed by module id.
    private(set) var localDevVersions: [String: [String]] = [:]
    /// Permissions the account reviewed for a local development module.
    private(set) var reviewedGrants: [String: [String]] = [:]

    init(client: GreenfieldClient) { self.client = client }

    static func defaultLocalDevRoots() -> [URL] {
        [
            FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
                .appendingPathComponent("Modula/DevModules"),
            URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Developer/modula-dev-modules"),
        ].compactMap { $0 }
    }

    /// Modules the account has installed (any non-removed state).
    var installedIDs: Set<String> { Set(installations.values.filter(\.isPresent).map(\.moduleId)) }

    /// In-flight catalogue load. Launch fires `load()` from bootstrap,
    /// `onAccountChange`, RootView and the dock; concurrent callers await the
    /// same load instead of returning immediately with empty data (the old
    /// `loading` bool) or re-running the full sequential load.
    @ObservationIgnored private var loadTask: Task<Void, Never>?

    func load() async {
        if let inFlight = loadTask { await inFlight.value; return }
        // Created on @MainActor, so the task runs on the main actor; no
        // suspension point sits between the check above and this assignment.
        // `defer` clears the handle on every exit so a later refresh can never
        // find a stale completed task and silently no-op.
        let epoch = catalogueEpoch
        let task = Task { [weak self] in
            guard let self, epoch == self.catalogueEpoch else { return }
            await self.runLoad()
        }
        loadTask = task
        defer { if epoch == catalogueEpoch { loadTask = nil } }
        await task.value
    }

    /// The actual load; see `load()` for the in-flight dedup.
    private func runLoad() async {
        guard !loading else { return }
        let epoch = catalogueEpoch
        loading = true
        defer { if epoch == catalogueEpoch { loading = false } }
        error = nil
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--uitest-local-module-session") {
            loaded = true
            mergeLocalDevModules()
            loadReviewedGrants()
            restoreLocalDevelopmentInstallations()
            installationsLoaded = true
            return
        }
        #endif
        do {
            let catalogue = try await client.completeCatalogue()
            guard epoch == catalogueEpoch else { return }
            products = catalogue.products
            catalogueTruncated = catalogue.truncated
            loaded = true
            let fetched = await Self.installationsResult(client: client, previous: installations)
            guard epoch == catalogueEpoch else { return }
            installations = fetched.installations
            if let known = fetched.known { installationsLoaded = known }
            // The cheap part (products + installed IDs) is what the UI needs to
            // paint. Eligibility (descriptors + package plans) runs off the
            // critical path in the background; the launch gate stays fail-closed
            // until it lands.
            refreshPackageEligibilityInBackground()
            saveOfflineGameCatalogue()
        } catch {
            guard epoch == catalogueEpoch else { return }
            self.error = "Product catalogue is unavailable. Pull to refresh."
            if GreenfieldClient.isConnectivityFailure(error) { restoreOfflineGameCatalogue() }
        }
        mergeLocalDevModules()
        restoreLocalDevelopmentInstallations()
    }

    /// Local-development installs live in the account artifact cache, not GreenField.
    /// A relaunch must keep that installation so a newer package is an update.
    private func restoreLocalDevelopmentInstallations() {
        guard let accountID, let activation else { return }
        for product in products where product.betaClassification == "local-development" {
            guard installations[product.moduleId]?.isPresent != true,
                  let release = activation.active(accountID: accountID, moduleId: product.moduleId),
                  Self.isLocalDevelopmentBuild(release) else { continue }
            installations[product.moduleId] = ModuleInstallation(
                moduleId: product.moduleId, status: "enabled", version: release.version
            )
        }
    }

    private func offlineGameCatalogueURL(account: String) -> URL {
        let digest = SHA256.hash(data: Data(account.utf8)).map { String(format: "%02x", $0) }.joined()
        return offlineGameCatalogueRoot.appendingPathComponent("\(digest).json")
    }

    private func verifiedOfflineGame(_ product: CatalogueProduct, account: String) -> ModuleCachedRelease? {
        guard product.productKind == "game", let activation,
              let release = activation.active(accountID: account, moduleId: product.moduleId),
              release.hostManifest.runtime == "web-game", release.gameSha256 != nil,
              (try? activation.store.frontendData(for: release)) != nil,
              (try? activation.store.verifiedGameEntry(for: release)) != nil else { return nil }
        return release
    }

    private func saveOfflineGameCatalogue() {
        guard let accountID else { return }
        let games = products.filter { verifiedOfflineGame($0, account: accountID) != nil }
        guard let data = try? JSONEncoder().encode(games) else { return }
        try? FileManager.default.createDirectory(at: offlineGameCatalogueRoot, withIntermediateDirectories: true)
        try? data.write(to: offlineGameCatalogueURL(account: accountID), options: .atomic)
    }

    private func restoreOfflineGameCatalogue() {
        guard let accountID,
              let data = try? Data(contentsOf: offlineGameCatalogueURL(account: accountID)),
              let cached = try? JSONDecoder().decode([CatalogueProduct].self, from: data) else { return }
        let games = cached.compactMap { product -> (CatalogueProduct, ModuleCachedRelease)? in
            guard let release = verifiedOfflineGame(product, account: accountID) else { return nil }
            return (product, release)
        }
        products = games.map { $0.0 }
        installations = Dictionary(uniqueKeysWithValues: games.map { item in
            (item.0.moduleId, ModuleInstallation(moduleId: item.0.moduleId, status: "enabled", version: item.1.version))
        })
        // Keep `loaded` false: offline launch uses the verified local release,
        // while install/update and online revocation decisions still need the registry.
        loaded = false
        // Verified offline games are not the account's installation
        // list, so they back no count either.
        installationsLoaded = false
    }

    /// Clears every account-derived in-memory field in one place, so sign-out
    /// and a direct account switch cannot drift apart. The offline catalogue
    /// assets on disk are device-level (verified local releases, re-keyed by
    /// account on restore) and are left alone; the per-account reviewed-grants
    /// files are account-derived and are deleted by the callers that know the
    /// departing account id.
    func clearAccountData() {
        catalogueEpoch = UUID()
        pendingDeletes.removeAll()
        packagePlans = [:]
        products = []
        catalogueTruncated = false
        installations = [:]
        listings = [:]
        listingFailed = []
        operations = [:]
        lifecycleErrors = [:]
        versionLists = [:]
        versionsFailed = []
        verifiedDescriptors = [:]
        eligibleGameReleases = [:]
        eligibleModulePackageReleases = [:]
        eligibleRollbackReleases = [:]
        eligibilityCache = [:]
        eligibilityTask?.cancel()
        eligibilityTask = nil
        eligibilityRerunRequested = false
        localDevVersions = [:]
        reviewedGrants = [:]
        activation?.reviews.clearForAccountChange()
        loading = false
        loaded = false
        installationsLoaded = false
        error = nil
        loadTask?.cancel()
        loadTask = nil
    }

    /// Deletes the departing account's reviewed-grants file, if any. Grants
    /// are account-derived; leaving the file would keep a departed identity's
    /// permission reviews on the device.
    private func deleteReviewedGrantsFile(for departingAccountID: String?) {
        guard let departingAccountID else { return }
        try? FileManager.default.removeItem(at: grantsURL(departingAccountID))
    }

    /// Drops the signed-in account's hub installation list. Cached bytes stay in that
    /// account's store and are not offered again until the same account signs in.
    func dropAccountScope() {
        // Setting `accountID` fires `didSet`, which deletes the departing
        // account's grants file and clears; the explicit clear also covers
        // the already-nil case (the shared account-change path ran first).
        accountID = nil
        clearAccountData()
    }

    /// Direct account switch / sign-out via the shared account-change path:
    /// the previous account's catalogue, installations, descriptors, grants,
    /// version lists and operations must not survive into the next account,
    /// and `loaded` must fall so `installGate` cannot answer from the old
    /// account's data and a failed reload cannot leave its catalogue on
    /// screen. Clearing `loading`/`loaded` also makes the in-flight load
    /// dedup moot for the switch: the post-switch load in `onAccountChange`
    /// is gated on the scope having changed, not on the stale flags.
    func resetForAccountChange() {
        // By the time the shared account-change path runs this, `accountID`
        // already holds the new account's id (or nil): clearing must not
        // delete the new account's grants file or nil its id, or its load
        // would run scopeless. The departing account's grants file was
        // already deleted by `accountID`'s `didSet` at assignment time.
        clearAccountData()
    }

    func product(_ id: String) -> CatalogueProduct? { products.first { $0.moduleId == id } }

    /// The operation already in `operations[id]`, as an island session
    /// (2026-12-16). Indeterminate only -- there is no progress feed --
    /// and the outcome stays the lifecycle UI's real state and error.
    private func beginIslandOperation(_ id: String) -> UUID {
        let verb = switch operations[id] {
        case .installing: "Installing"
        case .updating: "Updating"
        case .uninstalling: "Removing"
        case nil: "Working"
        }
        let name = product(id)?.name
        return ModulaToastCenter.shared.beginSession(
            id: "module.\(id)", title: name.map { "\(verb) \($0)" } ?? verb,
            symbol: "square.grid.2x2")
    }

    func isWebGameCached(_ id: String) -> Bool {
        activation?.active(accountID: accountID, moduleId: id)?.hostManifest.runtime == "web-game"
    }

    func isRollbackEligible(moduleID: String, releaseID: String) -> Bool {
        eligibleRollbackReleases[moduleID] == releaseID
    }

    /// A prior result cannot authorize a later rollback. Recheck the exact
    /// signed closure at launch; an unavailable registry leaves rollback closed.
    func refreshRollbackEligibility(for id: String) async {
        eligibleRollbackReleases[id] = nil
        guard loaded, let accountID, let activation,
              installations[id]?.isRunnable == true,
              eligibleGameReleases[id] != nil,
              let active = activation.active(accountID: accountID, moduleId: id) else { return }
        let candidate = active.version == installations[id]?.version
            ? activation.store.release(in: .previousGood, accountID: accountID, moduleId: id)
            : active
        guard let candidate, candidate.accountID == accountID,
              candidate.releaseId != eligibleGameReleases[id],
              candidate.hostManifest.runtime == "web-game",
              (try? activation.store.verifiedGameEntry(for: candidate)) != nil,
              await trustedPackageClosure(for: candidate),
              self.accountID == accountID else { return }
        eligibleRollbackReleases[id] = candidate.releaseId
    }

    /// The one package digest that counts for a product kind (N1). A
    /// panel counts only its panel package and a module only its module
    /// package; any other kind has no packaged frontend here, so a
    /// digest cached under it proves nothing.
    static func kindMatchingPackageDigest(productKind: String?,
                                          release: ModuleCachedRelease) -> String? {
        switch productKind {
        case "module": release.modulePackageSha256
        case "panel": release.panelPackageSha256
        default: nil
        }
    }

    /// Whether the installed release's verified bytes are missing from
    /// this device, so the reviewed redownload is the recovery (B1).
    /// A panel cached at the installed version without its panel
    /// package — frontend-only, or a module/game package under a panel
    /// id — is missing bytes, never a dead end that merely looks
    /// cached. Detail and the launch choke point share this one test.
    static func needsReviewedRedownload(productKind: String?, installedVersion: String,
                                        cached: ModuleCachedRelease?) -> Bool {
        guard let cached, cached.version == installedVersion else { return true }
        guard productKind == "panel" else { return false }
        return cached.panelPackageSha256 == nil
            || cached.modulePackageSha256 != nil || cached.gameSha256 != nil
    }

    /// A plan the person reviewed that is really a panel plan for this
    /// id: panel-category root and the full root-only shape check. No
    /// plan, another category, or a malformed shape is not reviewed
    /// panel authority, whatever is sitting in `packagePlans`.
    static func hasReviewedPanelPlan(_ plan: PackageInstallPlan?, moduleID: String) -> Bool {
        guard let plan, plan.package(moduleID)?.category == "panel" else { return false }
        return (try? validateSupportedPackagePlan(plan, moduleID: moduleID,
                                                  productKind: "panel")) != nil
    }

    /// Whether `/module/<id>` may open for this account. Before the catalogue has loaded
    /// (offline launch) the host can't decide and defers to the backend, which still
    /// rejects records for modules that aren't installed.
    func installGate(for id: String) -> ModuleInstallGate {
        if let cached = activation?.active(accountID: accountID, moduleId: id) {
            if loaded, product(id)?.betaClassification != "local-development" {
                guard let installation = installations[id], installation.isRunnable else { return .notInstalled }
                if product(id)?.productKind == "game" {
                    let eligible = installation.version == cached.version
                        ? eligibleGameReleases[id] : eligibleRollbackReleases[id]
                    guard eligible == cached.releaseId else { return .untrustedRelease }
                    if installation.version != cached.version {
                        return .runnable(descriptor: cached.descriptor)
                    }
                } else if product(id)?.productKind == "panel" {
                    // Only a verified panel package may open a panel: a
                    // frontend-only or module-package cache at the right
                    // version is missing bytes (B1), not a runnable panel.
                    guard !Self.needsReviewedRedownload(
                              productKind: "panel",
                              installedVersion: installation.version ?? cached.version,
                              cached: cached),
                          eligibleModulePackageReleases[id] == cached.releaseId else {
                        return .untrustedRelease
                    }
                } else if Self.kindMatchingPackageDigest(
                              productKind: product(id)?.productKind, release: cached) != nil {
                    guard installation.version == cached.version,
                          eligibleModulePackageReleases[id] == cached.releaseId else {
                        return .untrustedRelease
                    }
                } else if cached.modulePackageSha256 != nil || cached.panelPackageSha256 != nil {
                    // A package digest that does not match the kind (N1).
                    return .untrustedRelease
                } else if installation.version != cached.version {
                    return .notInstalled
                }
            }
            return .runnable(descriptor: verifiedDescriptors[id] ?? cached.descriptor)
        }
        guard loaded else { return .runnable(descriptor: nil) }
        guard let installation = installations[id], installation.isRunnable else { return .notInstalled }
        let descriptor = verifiedDescriptors[id].flatMap { $0.version == installation.version ? $0 : nil }
        return .runnable(descriptor: descriptor)
    }

    func loadListing(_ id: String, force: Bool = false) async {
        let epoch = catalogueEpoch
        let target = product(id)?.latestVersion
        if !force, let cached = listings[id], target == nil || target == cached.latestVersion { return }
        do {
            let listing = try await client.moduleListing(id)
            guard epoch == catalogueEpoch, !Task.isCancelled, target == product(id)?.latestVersion else { return }
            listings[id] = listing
            listingFailed.remove(id)
        } catch {
            guard epoch == catalogueEpoch, !Task.isCancelled, target == product(id)?.latestVersion else { return }
            listingFailed.insert(id)
        }
    }

    func refreshInstallations() async {
        let epoch = catalogueEpoch
        let fetched = await Self.installationsResult(client: client, previous: installations)
        guard epoch == catalogueEpoch else { return }
        installations = fetched.installations
        if let known = fetched.known { installationsLoaded = known }
        await refreshPackageEligibility(forceFresh: true)
        guard epoch == catalogueEpoch else { return }
        restoreLocalDevelopmentInstallations()
    }

    /// Runs the eligibility pass, coalescing concurrent requests onto one
    /// in-flight pass. `forceFresh` waits out any pass that may have snapshotted
    /// pre-change state and then runs a new one; used after an install, update
    /// or uninstall changed versions.
    private func refreshPackageEligibility(forceFresh: Bool = false) async {
        let epoch = catalogueEpoch
        while let running = eligibilityTask {
            await running.value
            if !forceFresh || epoch != catalogueEpoch { return }
        }
        let task = startEligibilityTask()
        eligibilityTask = task
        await task.value
    }

    /// Starts the eligibility pass in the background unless one is already
    /// running (in which case it is asked to run once more for the newer snapshot).
    private func refreshPackageEligibilityInBackground() {
        guard eligibilityTask == nil else {
            eligibilityRerunRequested = true
            return
        }
        eligibilityTask = startEligibilityTask()
    }

    private func startEligibilityTask() -> Task<Void, Never> {
        let epoch = catalogueEpoch
        return Task {
            repeat {
                guard epoch == catalogueEpoch else { return }
                eligibilityRerunRequested = false
                await runEligibilityPass()
                guard epoch == catalogueEpoch else { return }
            } while eligibilityRerunRequested
            eligibilityTask = nil
        }
    }

    /// One eligibility evaluation. Descriptors and package plans are fetched
    /// with at most `maxEligibilityInFlight` requests in flight; entries whose
    /// (module, release, version) key is unchanged reuse the cached outcome
    /// with no network at all. All local store reads and all eligibility
    /// decisions run here on the MainActor; only the network fetches run
    /// concurrently. Results replace the three eligible maps atomically, so
    /// readers never see a half-cleared map.
    private func runEligibilityPass() async {
        let epoch = catalogueEpoch
        let accountID = accountID
        let greenfield = client
        let snapshotProducts = products
        let snapshotInstallations = installations

        // Phase 0 — local snapshot: which entries need a network check.
        var newGameEligible: [String: String] = [:]
        var newModuleEligible: [String: String] = [:]
        var newRollbackEligible: [String: String] = [:]
        var misses: [EligibilityWorkItem] = []
        for product in snapshotProducts where product.betaClassification != "local-development" {
            // A revoked theme may no longer be runnable, but its local
            // bytes still need the revocation; everything else must run.
            guard snapshotInstallations[product.moduleId]?.isRunnable == true
                    || (product.productKind == "theme"
                        && snapshotInstallations[product.moduleId]?.isPresent == true) else { continue }
            let active = activation?.active(accountID: accountID, moduleId: product.moduleId)
            let installedVersion = snapshotInstallations[product.moduleId]?.version
            if product.productKind == "game" {
                let candidate: ModuleCachedRelease?
                if let accountID, let activation {
                    candidate = active?.version == installedVersion
                        ? activation.store.release(in: .previousGood, accountID: accountID, moduleId: product.moduleId)
                        : active
                } else {
                    candidate = nil
                }
                let key = EligibilityCacheKey(accountID: accountID, moduleId: product.moduleId,
                                              releaseId: active?.releaseId, version: installedVersion,
                                              rollbackReleaseId: candidate?.releaseId)
                if let cached = eligibilityCache[key], ModuleEligibilityFreshness.isFresh(checkedAt: cached.checkedAt) {
                    if let releaseId = cached.gameReleaseId { newGameEligible[product.moduleId] = releaseId }
                    if let releaseId = cached.rollbackReleaseId { newRollbackEligible[product.moduleId] = releaseId }
                } else {
                    misses.append(EligibilityWorkItem(moduleId: product.moduleId, isGame: true, active: active,
                                                      installedVersion: installedVersion, rollbackCandidate: candidate,
                                                      cacheKey: key))
                }
            } else if product.productKind == "module" || product.productKind == "panel" {
                // Local pre-checks mirror the network pass: without an active
                // release, a package digest, or a matching version there is
                // nothing to verify, and no descriptor fetch is spent on it.
                guard let active,
                      let packageDigest = Self.kindMatchingPackageDigest(
                          productKind: product.productKind, release: active),
                      active.version == installedVersion else { continue }
                let key = EligibilityCacheKey(accountID: accountID, moduleId: product.moduleId,
                                              releaseId: active.releaseId, version: installedVersion,
                                              rollbackReleaseId: nil)
                if let cached = eligibilityCache[key], ModuleEligibilityFreshness.isFresh(checkedAt: cached.checkedAt) {
                    if let releaseId = cached.moduleReleaseId { newModuleEligible[product.moduleId] = releaseId }
                } else {
                    misses.append(EligibilityWorkItem(moduleId: product.moduleId, isGame: false, active: active,
                                                      installedVersion: installedVersion, rollbackCandidate: nil,
                                                      packageDigest: packageDigest, cacheKey: key))
                }
            } else if product.productKind == "theme" {
                // No cached outcome: every pass re-reads the descriptor, so
                // a revocation stops the theme within the same freshness
                // discipline as modules. Nothing local, no fetch.
                guard downloadedThemeEntry(product.moduleId) != nil else { continue }
                let key = EligibilityCacheKey(accountID: accountID, moduleId: product.moduleId,
                                              releaseId: nil, version: installedVersion,
                                              rollbackReleaseId: nil)
                misses.append(EligibilityWorkItem(moduleId: product.moduleId, isGame: false, isTheme: true,
                                                  active: nil, installedVersion: installedVersion,
                                                  rollbackCandidate: nil, cacheKey: key))
            }
        }

        // Phase 1 — descriptors, bounded-parallel. A failed fetch leaves the
        // entry uncached so the next load retries it.
        var descriptors: [String: JSONValue] = [:]
        var start = 0
        while start < misses.count {
            let end = min(start + Self.maxEligibilityInFlight, misses.count)
            let chunk = Array(misses[start..<end])
            start = end
            await withTaskGroup(of: (String, JSONValue?).self) { group in
                for item in chunk {
                    let moduleId = item.moduleId
                    group.addTask { [greenfield] in
                        (moduleId, try? await greenfield.installedDistributionDescriptor(moduleId))
                    }
                }
                for await (moduleId, descriptor) in group {
                    if let descriptor { descriptors[moduleId] = descriptor }
                }
            }
        }

        guard epoch == catalogueEpoch else { return }
        // Phase 2 — descriptor guards (MainActor). Fully evaluated entries are
        // cached, eligible or not; entries whose fetch failed stay uncached.
        var gameReleaseIDs: [String: String] = [:]
        var closureNeeds: [EligibilityClosureNeed] = []
        for item in misses {
            guard let descriptor = descriptors[item.moduleId] else { continue }
            if item.isTheme {
                // Theme bytes are mutated here, in phase 2, so the
                // snapshot account is checked here too (N2) — a pass
                // that started under another account changes nothing.
                if self.accountID == accountID {
                    applyThemeRevocationFreshness(item.moduleId, descriptor: descriptor)
                }
            } else if item.isGame {
                guard descriptor["moduleId"]?.string == item.moduleId,
                      descriptor["launchEligible"]?.bool == true,
                      descriptor["currentRelease"]?["trust"]?["verified"]?.bool == true,
                      descriptor["currentRelease"]?["revoked"]?.bool == false,
                      let releaseID = descriptor["currentRelease"]?["releaseId"]?.string,
                      descriptor["permissionReview"]?["releaseId"]?.string == releaseID,
                      descriptor["permissionReview"]?["status"]?.string == "approved" else {
                    eligibilityCache[item.cacheKey] = EligibilityCacheValue()
                    continue
                }
                gameReleaseIDs[item.moduleId] = releaseID
                if let active = item.active, active.releaseId == releaseID {
                    closureNeeds.append(EligibilityClosureNeed(moduleId: item.moduleId, isRollback: false, release: active))
                }
                if let candidate = item.rollbackCandidate,
                   let accountID, candidate.accountID == accountID,
                   candidate.releaseId != releaseID,
                   candidate.hostManifest.runtime == "web-game",
                   (try? activation?.store.verifiedGameEntry(for: candidate)) != nil {
                    closureNeeds.append(EligibilityClosureNeed(moduleId: item.moduleId, isRollback: true, release: candidate))
                }
            } else {
                guard let active = item.active,
                      let packageDigest = item.packageDigest,
                      active.version == item.installedVersion,
                      descriptor["moduleId"]?.string == item.moduleId,
                      descriptor["launchEligible"]?.bool == true,
                      descriptor["permissionReview"]?["status"]?.string == "approved",
                      descriptor["currentRelease"]?["releaseId"]?.string == active.releaseId,
                      descriptor["currentRelease"]?["trust"]?["verified"]?.bool == true,
                      descriptor["currentRelease"]?["trust"]?["signatureState"]?.string == "verified",
                      descriptor["currentRelease"]?["trust"]?["publisherVerified"]?.bool == true,
                      descriptor["currentRelease"]?["revoked"]?.bool == false,
                      descriptor["currentRelease"]?["artifacts"]?.array?.contains(where: {
                          $0["digest"]?.string == packageDigest &&
                          $0["immutable"]?.bool == true &&
                          $0["requiredForOfflineLaunch"]?.bool == true
                      }) == true,
                      (try? activation?.store.frontendData(for: active)) != nil else {
                    eligibilityCache[item.cacheKey] = EligibilityCacheValue()
                    continue
                }
                newModuleEligible[item.moduleId] = active.releaseId
                eligibilityCache[item.cacheKey] = EligibilityCacheValue(moduleReleaseId: active.releaseId)
            }
        }

        // Phase 3 — package-install plans for the closure checks the descriptor
        // pass actually needs, bounded-parallel. The plan body mirrors
        // `trustedPackageClosure`; only the fetch runs concurrently, the
        // eligibility decision stays on the MainActor below.
        var closurePlans: [String: JSONValue] = [:]
        start = 0
        while start < closureNeeds.count {
            let end = min(start + Self.maxEligibilityInFlight, closureNeeds.count)
            let chunk = Array(closureNeeds[start..<end])
            start = end
            await withTaskGroup(of: (String, JSONValue?).self) { group in
                for need in chunk {
                    let moduleId = need.release.moduleId
                    let version = need.release.version
                    let key = "\(need.moduleId)#\(need.isRollback)"
                    group.addTask { [greenfield] in
                        let body: JSONValue = .object([
                            "platform": .string("ios"), "hostVersion": .string(ModulaHost.version),
                            "version": .string(version), "cachedPublicDigests": .array([]),
                        ])
                        let plan = try? await greenfield.authenticatedJSON(
                            "POST", path: "/v1/modules/\(moduleId)/package-install-plan", body: body)
                        return (key, plan)
                    }
                }
                for await (key, plan) in group {
                    if let plan { closurePlans[key] = plan }
                }
            }
        }
        guard epoch == catalogueEpoch else { return }
        var closureEligible: [String: Bool] = [:]
        for need in closureNeeds {
            let key = "\(need.moduleId)#\(need.isRollback)"
            closureEligible[key] = closurePlans[key].map { RollbackPackageClosure.isEligible($0, for: need.release) } ?? false
        }

        // Phase 4 — apply closure outcomes. A failed active closure keeps the
        // game ineligible AND skips its rollback, exactly as before.
        for item in misses where item.isGame {
            guard let releaseID = gameReleaseIDs[item.moduleId] else { continue }
            var value = EligibilityCacheValue()
            if let active = item.active, active.releaseId == releaseID {
                guard closureEligible["\(item.moduleId)#false"] == true else {
                    eligibilityCache[item.cacheKey] = value
                    continue
                }
                newGameEligible[item.moduleId] = releaseID
                value.gameReleaseId = releaseID
            } else {
                newGameEligible[item.moduleId] = releaseID
                value.gameReleaseId = releaseID
            }
            if let candidate = item.rollbackCandidate,
               closureEligible["\(item.moduleId)#true"] == true {
                newRollbackEligible[item.moduleId] = candidate.releaseId
                value.rollbackReleaseId = candidate.releaseId
            }
            eligibilityCache[item.cacheKey] = value
        }

        // A pass that started under another account drops its results.
        guard self.accountID == accountID else { return }
        eligibleGameReleases = newGameEligible
        eligibleModulePackageReleases = newModuleEligible
        eligibleRollbackReleases = newRollbackEligible
    }

    private func trustedPackageClosure(for release: ModuleCachedRelease) async -> Bool {
        let body: JSONValue = .object([
            "platform": .string("ios"), "hostVersion": .string(ModulaHost.version),
            "version": .string(release.version), "cachedPublicDigests": .array([]),
        ])
        guard let plan = try? await client.authenticatedJSON(
            "POST", path: "/v1/modules/\(release.moduleId)/package-install-plan", body: body) else { return false }
        return RollbackPackageClosure.isEligible(plan, for: release)
    }

    /// Installed modules belong to the signed-in account. Signed out (or the session was
    /// rejected) means nothing is installed; a transient failure keeps the last known set.
    /// Previously a failed fetch always kept the old set, so after signing out (or into
    /// another account) the hub still showed the previous account's modules as "Open".
    static func installations(client: GreenfieldClient, previous: [String: ModuleInstallation]) async -> [String: ModuleInstallation] {
        await installationsResult(client: client, previous: previous).installations
    }

    /// The same fetch, saying whether the server actually answered.
    /// `known` is true only on a successful installed-modules read,
    /// false when the set was cleared without one (no session, a
    /// rejected session -- an empty set that must not read as "0
    /// installed"), and nil on a transient failure, which keeps the
    /// previous set and whatever was already known about it.
    static func installationsResult(client: GreenfieldClient, previous: [String: ModuleInstallation]) async -> (installations: [String: ModuleInstallation], known: Bool?) {
        guard await client.hasSession() else { return ([:], false) }
        do {
            let items = try await client.installedModules()
            return (Dictionary(items.map { ($0.moduleId, $0) }, uniquingKeysWith: { first, _ in first }), true)
        } catch APIError.unauthenticated, APIError.rejected(401, _), APIError.rejected(403, _), APIError.accountChanged {
            return ([:], false)
        } catch {
            return (previous, nil)
        }
    }

    static func installedIDs(client: GreenfieldClient, previous: Set<String>) async -> Set<String> {
        let prior = Dictionary(uniqueKeysWithValues: previous.map { ($0, ModuleInstallation(moduleId: $0, status: "enabled", version: nil)) })
        return Set(await installations(client: client, previous: prior).values.filter(\.isPresent).map(\.moduleId))
    }

    /// Installs (granting the permissions the listing declared and the user reviewed),
    /// then waits until the installation is enabled. Returns true when it can be opened.
    @discardableResult
    func preparePackagePlan(_ id: String, version: String?) async throws -> PackageInstallPlan? {
        if let restriction = ModuleHostRuntime.restriction(for: listings[id], moduleID: id, version: version) {
            throw restriction
        }
        let shared = SharedWebRuntimeStore(moduleCacheRoot: ModuleArtifactStore().root)
        let digests = shared.installedDigests().filter { (try? shared.verifiedEngine(sha256: $0)) != nil }
        do {
            // Games resolve their install closure through the GUBIC
            // endpoint, not the generic modules one: the game plan pins the
            // game-content package plus its Gubic runtime. Validation, disk
            // check, install and activation below are shared and unchanged.
            let epoch = catalogueEpoch
            let binding = try await session(for: epoch)
            var plan: PackageInstallPlan
            if product(id)?.productKind == "game" {
                plan = try await client.gameInstallPlan(id, cachedPublicDigests: digests)
            } else {
                plan = try await client.packageInstallPlan(id, version: version, cachedPublicDigests: digests)
            }
            try validateSupportedPackagePlan(plan, moduleID: id)
            try requireDiskCapacity(for: plan)
            try await checkSession(binding, epoch: epoch)
            plan.reviewedBy = binding
            return plan
        } catch APIError.rejected(404, "NOT_FOUND") {
            return nil
        }
    }

    /// Restores content removed from this device while preserving the account's
    /// existing installation and grants. The exact closure is reviewed again
    /// before any bytes are downloaded.
    func redownloadInstalledPackage(_ id: String, approvedPlan: PackageInstallPlan?) async -> Bool {
        guard operations[id] == nil,
              let installation = installations[id], installation.isRunnable,
              let version = installation.version,
              let approvedPlan,
              let approvedRoot = approvedPlan.package(id), approvedRoot.version == version else {
            return false
        }
        operations[id] = .installing
        lifecycleErrors[id] = nil
        let epoch = catalogueEpoch
        let islandToken = beginIslandOperation(id)
        defer {
            if epoch == catalogueEpoch { operations[id] = nil }
            ModulaToastCenter.shared.endSession(id: "module.\(id)", token: islandToken)
        }
        do {
            let binding = try await session(for: epoch)
            let fresh = try await preparePackagePlan(id, version: version)
            try await checkSession(binding, epoch: epoch)
            guard approvedPlan.reviewedBy == binding, fresh?.lockSha256 == approvedPlan.lockSha256 else {
                lifecycleErrors[id] = "The package download plan changed. Review its size and dependencies again."
                return false
            }
            packagePlans[id] = approvedPlan
            await activateVerifiedFrontend(id)
            try await checkSession(binding, epoch: epoch)
            guard accountID != nil, packageInstallMatches(plan: approvedPlan, moduleID: id) else {
                packagePlans[id] = nil
                lifecycleErrors[id] = lifecycleErrors[id] ?? "The reviewed package could not be activated."
                return false
            }
            return true
        } catch {
            guard epoch == catalogueEpoch else { return false }
            packagePlans[id] = nil
            lifecycleErrors[id] = error.localizedDescription
            return false
        }
    }

    /// Dispatch only package shapes whose bytes have a complete native verifier.
    /// Unknown categories and dependency graphs remain fail-closed.
    func validateSupportedPackagePlan(_ plan: PackageInstallPlan, moduleID: String) throws {
        guard let product = product(moduleID) else { throw ModuleActivationError.incompatible }
        try Self.validateSupportedPackagePlan(plan, moduleID: moduleID, productKind: product.productKind)
    }

    static func validateSupportedPackagePlan(_ plan: PackageInstallPlan, moduleID: String,
                                             productKind: String) throws {
        guard let root = plan.package(moduleID) else { throw ModuleActivationError.incompatible }
        if plan.packages.contains(where: { $0.mediaType == RNContributionPackage.mediaType }),
           !RNContributionPolicy.allows(.thirdPartyDownloaded) {
            throw ModuleHostRuntime.Restriction.downloadedReactNative
        }
        if productKind == "panel" || productKind == "theme" {
            // Root-only, exactly as the server admits them (#474): one
            // package, the thing requested, no dependencies — a panel or
            // theme can never be pulled in behind a permission review,
            // and no dependency can ride in behind one either. A theme
            // requires nothing; a panel's capabilities must be hosted.
            guard PackageMediaCompatibility.dispatch(
                schemaVersion: PackageMediaCompatibility.packageSchemaVersion,
                category: root.category, mediaType: root.mediaType
            ) == (productKind == "panel" ? .panelContent : .themeContent),
                  plan.packages.count == 1, plan.packages.first?.id == moduleID,
                  plan.requested == moduleID, root.dependencies.isEmpty,
                  productKind == "theme"
                    ? root.requiredCapabilities.isEmpty
                    : root.requiredCapabilities.allSatisfy(ModuleCapabilityBroker.hostSupports) else {
                throw ModuleActivationError.incompatible
            }
            return
        }
        if productKind == "game" {
            guard PackageMediaCompatibility.dispatch(
                schemaVersion: PackageMediaCompatibility.packageSchemaVersion,
                category: root.category, mediaType: root.mediaType
            ) == .gubicGame,
                  plan.packages.count == 2, root.dependencies.count == 1,
                  let runtime = plan.package(root.dependencies[0]),
                  PackageMediaCompatibility.dispatch(
                    schemaVersion: PackageMediaCompatibility.packageSchemaVersion,
                    category: runtime.category, mediaType: runtime.mediaType
                  ) == .gubicRuntime,
                  runtime.sharing == "public-immutable", runtime.dependencies.isEmpty,
                  root.requiredCapabilities.allSatisfy(ModuleCapabilityBroker.hostSupports),
                  runtime.requiredCapabilities.allSatisfy(ModuleCapabilityBroker.hostSupports) else {
                throw ModuleActivationError.incompatible
            }
            return
        }
        guard productKind == "module",
              PackageMediaCompatibility.dispatch(
                schemaVersion: PackageMediaCompatibility.packageSchemaVersion,
                category: root.category, mediaType: root.mediaType
              ) == .moduleContent else {
            throw ModuleActivationError.incompatible
        }
        // Module-to-module dependency closures: a module plan may carry more
        // than one package only when every package is itself module content,
        // the requested module is the root (the first package and the plan's
        // requested id), every package's dependencies stay inside the lock,
        // the package graph is acyclic, and every package's required
        // capabilities are host-supported. Anything else stays fail-closed,
        // exactly as the single-package rule was.
        let packageIDs = Set(plan.packages.map(\.id))
        guard !plan.packages.isEmpty,
              plan.packages.first?.id == moduleID, plan.requested == moduleID,
              plan.packages.allSatisfy({ $0.category == "module" }),
              plan.packages.allSatisfy({ Set($0.dependencies).isSubset(of: packageIDs) }),
              plan.packages.allSatisfy({ $0.requiredCapabilities.allSatisfy(ModuleCapabilityBroker.hostSupports) }) else {
            throw ModuleActivationError.incompatible
        }
        // Depth-first cycle check over the package graph (the same visiting-set
        // pattern as the Moliboo package resolver in MolibooPackages.swift).
        var visiting = Set<String>()
        var visited = Set<String>()
        func isAcyclic(_ id: String) -> Bool {
            if visited.contains(id) { return true }
            if !visiting.insert(id).inserted { return false }
            guard let package = plan.package(id) else { return false }
            for dependency in package.dependencies where !isAcyclic(dependency) { return false }
            visiting.remove(id)
            visited.insert(id)
            return true
        }
        guard plan.packages.allSatisfy({ isAcyclic($0.id) }) else {
            throw ModuleActivationError.incompatible
        }
    }

    func activeReleaseMatches(_ release: ModuleCachedRelease, plan: PackageInstallPlan, moduleID: String) -> Bool {
        guard let activation, let root = plan.package(moduleID), release.moduleId == moduleID,
              release.version == root.version, release.releaseId == root.releaseID else { return false }
        if root.category == "module" {
            return release.modulePackageSha256 == root.sha256 &&
                (try? activation.store.verifiedModuleFrontend(for: release)) != nil
        }
        if root.category == "panel" {
            return release.panelPackageSha256 == root.sha256 &&
                (try? activation.store.verifiedPanelFrontend(for: release)) != nil
        }
        if root.category == "theme" { return themeInstallMatches(root) }
        guard root.category == "game-content", release.gameSha256 == root.sha256,
              root.dependencies.count == 1, let runtime = plan.package(root.dependencies[0]),
              release.runtimeSha256 == runtime.sha256 else { return false }
        return (try? SharedWebRuntimeStore(moduleCacheRoot: activation.store.root)
            .verifiedEngine(sha256: runtime.sha256)) != nil
    }

    func downloadedThemeEntry(_ id: String) -> DownloadedThemeStore.Entry? {
        appearance?.downloadedThemeEntries.first { $0.id == id }
    }

    /// The reviewed theme release is on this device: installed, or waiting
    /// as a pending update the person has not chosen. Version identity is
    /// the signed release's; the store re-verifies the bytes on every read.
    /// This proves version, not the theme.json digest (N3): the plan
    /// carries only the archive digest, which the theme store has never
    /// seen, and releases are immutable — the digest binding happens in
    /// `installVerifiedTheme`, where the archive is actually verified.
    func themeInstallMatches(_ root: PackageInstallPlan.Package) -> Bool {
        guard root.category == "theme", let entry = downloadedThemeEntry(root.id),
              !entry.isRevoked else { return false }
        return entry.release.version == root.version || entry.pending?.version == root.version
    }

    /// Whether a reviewed plan actually landed, per category. Themes have
    /// no cached module release, so callers must not demand one.
    func packageInstallMatches(plan: PackageInstallPlan, moduleID: String) -> Bool {
        guard let root = plan.package(moduleID) else { return false }
        if root.category == "theme" { return themeInstallMatches(root) }
        guard let accountID, let active = activation?.active(accountID: accountID, moduleId: moduleID),
              active.version == root.version else { return false }
        return activeReleaseMatches(active, plan: plan, moduleID: moduleID)
    }

    /// The theme.json digest a revocation must name for one version —
    /// never the archive digest, which the theme store has never seen.
    static func themeRevocationDigest(entry: DownloadedThemeStore.Entry, version: String) -> String? {
        if entry.release.version == version { return entry.release.sha256 }
        if entry.pending?.version == version { return entry.pending?.sha256 }
        return nil
    }

    /// Revocation freshness for an installed theme. Only an explicit
    /// registry answer acts: revoked, or trust no longer verified, for
    /// the exact local version. A failed fetch never reaches here, so
    /// offline keeps the previously verified theme, as modules do.
    func applyThemeRevocationFreshness(_ id: String, descriptor: JSONValue) {
        guard descriptor["moduleId"]?.string == id,
              let release = descriptor["currentRelease"],
              let version = release["version"]?.string,
              release["revoked"]?.bool == true || release["trust"]?["verified"]?.bool == false,
              let entry = downloadedThemeEntry(id),
              let digest = Self.themeRevocationDigest(entry: entry, version: version) else { return }
        try? appearance?.revokeDownloadedTheme(id: id, sha256: digest)
    }

    private func requireDiskCapacity(for plan: PackageInstallPlan) throws {
        let fresh = plan.packages.filter { !plan.reusedDigests.contains($0.sha256) }
        let bytes = fresh.reduce(Int64(32 * 1_024 * 1_024)) { total, package in
            total + package.compressedBytes + package.installedBytes
        }
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        guard let support,
              let values = try? support.deletingLastPathComponent().resourceValues(forKeys: [
                .volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey]),
              let available = values.volumeAvailableCapacityForImportantUsage
                ?? values.volumeAvailableCapacity.map(Int64.init) else {
            throw PackagePlanningError.storageUnavailable
        }
        guard available >= bytes else { throw PackagePlanningError.insufficientStorage }
    }

    /// Consent can outlive a catalogue refresh. Recheck the target after
    /// plan discovery, including when a sheet passes its reviewed lock.
    private func validateOffer(_ id: String, version: String?, plan: PackageInstallPlan?, binding: GreenfieldClient.AccountBinding) throws {
        if let restriction = ModuleHostRuntime.restriction(for: listings[id], moduleID: id, version: version) {
            throw restriction
        }
        if let latest = product(id), latest.latestVersion == version, !latest.downloadable {
            throw ModuleActivationError.untrusted
        }
        if let plan {
            guard plan.reviewedBy == binding else { throw APIError.accountChanged }
            guard plan.requested == id, let version, plan.package(id)?.version == version else { throw APIError.invalidResponse }
            try validateSupportedPackagePlan(plan, moduleID: id)
        }
    }

    func install(_ id: String, permissions: [String], approvedPlan: PackageInstallPlan? = nil) async -> Bool {
        if product(id)?.betaClassification == "local-development" {
            return await installLocalDevelopment(id, permissions: permissions) ?? false
        }
        guard operations[id] == nil else { return false }
        if let latest = product(id), !latest.downloadable {
            lifecycleErrors[id] = ProductHubCatalogue.unavailableReason(latest)
            return false
        }
        operations[id] = .installing
        lifecycleErrors[id] = nil
        let epoch = catalogueEpoch
        let islandToken = beginIslandOperation(id)
        defer {
            if epoch == catalogueEpoch { operations[id] = nil }
            ModulaToastCenter.shared.endSession(id: "module.\(id)", token: islandToken)
        }
        do {
            let binding = try await session(for: epoch)
            // Same as `switchVersion`: the review sheet already fetched this
            // plan and the user consented to it; the server still enforces
            // the lock (packageLockSha256 below).
            let discovered: PackageInstallPlan?
            if let approvedPlan {
                discovered = approvedPlan
            } else {
                discovered = try await preparePackagePlan(id, version: product(id)?.latestVersion)
            }
            try await checkSession(binding, epoch: epoch)
            guard discovered?.lockSha256 == approvedPlan?.lockSha256 else {
                lifecycleErrors[id] = "The package download plan changed. Review its size and dependencies again."
                return false
            }
            let packagePlan = approvedPlan
            try validateOffer(id, version: product(id)?.latestVersion, plan: packagePlan, binding: binding)
            if let packagePlan { packagePlans[id] = packagePlan }
            // No signed plan and no code in the app means nothing this
            // build could ever open: refuse before the account gains an
            // installation that only looks installed. Bundled modules
            // keep their plan-less path; local development returned above.
            guard packagePlan != nil || bundledCodeIDs.contains(id) else {
                lifecycleErrors[id] = "This product has no signed package this version of modula can run yet."
                return false
            }
            _ = try await client.installModule(id, version: product(id)?.latestVersion, approvedPermissions: permissions,
                                               idempotencyKey: Self.key("install", id),
                                               packageLockSha256: packagePlan?.lockSha256,
                                               cachedPublicDigests: packagePlan?.reusedDigests ?? [], expectedAccount: binding)
            try await checkSession(binding, epoch: epoch)
            let settled = try await settle(id, binding: binding, epoch: epoch, enableIfDisabled: true) { $0?.isRunnable == true }
            try await checkSession(binding, epoch: epoch)
            if settled {
                await activateVerifiedFrontend(id)
                try await checkSession(binding, epoch: epoch)
                if let packagePlan {
                    guard accountID != nil, packageInstallMatches(plan: packagePlan, moduleID: id) else {
                        lifecycleErrors[id] = "The signed package could not be activated on this device. Its previous verified content remains available."
                        return false
                    }
                }
            }
            return epoch == catalogueEpoch && settled
        } catch {
            guard epoch == catalogueEpoch else { return false }
            lifecycleErrors[id] = Self.message(error, verb: "install")
            await refreshInstallations()
            return false
        }
    }

    /// Drops cached eligibility outcomes for one module. Called when its
    /// server-side state changes without a version/install change (a permission
    /// review approval), so the next pass re-checks instead of serving the
    /// pre-approval outcome.
    private func invalidateEligibility(for id: String) {
        eligibilityCache = eligibilityCache.filter { $0.key.moduleId != id }
    }

    /// Approves the module's full permission list, including ones an earlier review left denied.
    @discardableResult
    func allowPermissions(_ id: String, permissions: [String]) async -> Bool {
        guard operations[id] == nil, !permissions.isEmpty else { return false }
        operations[id] = .updating
        lifecycleErrors[id] = nil
        let islandToken = beginIslandOperation(id)
        defer {
            operations[id] = nil
            ModulaToastCenter.shared.endSession(id: "module.\(id)", token: islandToken)
        }
        do {
            try await client.reviewModulePermissions(id, approvedPermissions: permissions, idempotencyKey: Self.key("permissions", id))
            invalidateEligibility(for: id)
            await refreshInstallations()
            await activateVerifiedFrontend(id)
            return true
        } catch {
            lifecycleErrors[id] = Self.message(error, verb: "update permissions")
            return false
        }
    }

    @discardableResult
    func update(_ id: String) async -> Bool {
        let reviewed = requestedLocalPermissions(id).map(\.permission)
        if product(id)?.betaClassification == "local-development" {
            return await installLocalDevelopment(id, permissions: reviewed) ?? false
        }
        guard operations[id] == nil, let latest = product(id)?.latestVersion else { return false }
        operations[id] = .updating
        lifecycleErrors[id] = nil
        let epoch = catalogueEpoch
        let islandToken = beginIslandOperation(id)
        defer {
            if epoch == catalogueEpoch { operations[id] = nil }
            ModulaToastCenter.shared.endSession(id: "module.\(id)", token: islandToken)
        }
        do {
            let binding = try await session(for: epoch)
            let discovered = try await preparePackagePlan(id, version: latest)
            try await checkSession(binding, epoch: epoch)
            if discovered != nil {
                lifecycleErrors[id] = "This package update needs dependency review before it can be activated."
                return false
            }
            try validateOffer(id, version: latest, plan: nil, binding: binding)
            try await client.updateModule(id, version: latest, approvedPermissionIncrease: false, idempotencyKey: Self.key("update", id), expectedAccount: binding)
            let settled = try await settle(id, binding: binding, epoch: epoch, enableIfDisabled: true) { $0?.isRunnable == true && $0?.version.map { !ModuleVersion.isOlder($0, than: latest) } ?? true }
            try await checkSession(binding, epoch: epoch)
            if settled {
                await activateVerifiedFrontend(id)
                try await checkSession(binding, epoch: epoch)
            }
            return epoch == catalogueEpoch && settled
        } catch {
            guard epoch == catalogueEpoch else { return false }
            lifecycleErrors[id] = Self.message(error, verb: "update")
            await refreshInstallations()
            return false
        }
    }

    /// Loads the registry's versions for a module relative to this account's installation.
    func loadVersions(_ id: String) async {
        let epoch = catalogueEpoch
        let hasSession = await client.hasSession()
        guard epoch == catalogueEpoch else { return }
        guard hasSession else {
            versionLists[id] = nil
            return
        }
        do {
            let versions = try await client.moduleVersions(id)
            guard epoch == catalogueEpoch else { return }
            versionLists[id] = versions
            versionsFailed.remove(id)
        } catch {
            guard epoch == catalogueEpoch else { return }
            versionsFailed.insert(id)
        }
    }

    /// Fetches the confirmation facts for moving to `version` and verifies the target's
    /// install descriptor against the public registry before anything is shown or sent.
    func prepareVersionSwitch(_ id: String, to version: String) async throws -> ModuleVersionPreview {
        let epoch = catalogueEpoch
        let binding = try await session(for: epoch)
        var preview = try await client.previewModuleVersion(id, version: version)
        guard preview.moduleId == id, preview.toVersion == version else { throw InstallDescriptorVerificationError.wrongRelease }
        let facts = try await client.registryReleaseFacts(id, version: version)
        try InstallDescriptorVerifier.verify(preview.descriptor, moduleId: id, version: version, registry: facts, registryHost: await client.apiOriginHost)
        try await checkSession(binding, epoch: epoch)
        preview.reviewedBy = binding
        return preview
    }

    /// Switches the installation to the previewed version (upgrade or downgrade), consenting
    /// to exactly the new permissions the user saw, then waits for the server to settle.
    @discardableResult
    func switchVersion(_ id: String, preview: ModuleVersionPreview, approvedPlan: PackageInstallPlan? = nil) async -> Bool {
        guard operations[id] == nil else { return false }
        // A review sheet can outlive a catalogue refresh. Apply the
        // latest row only when it describes the requested version.
        if let latest = product(id), preview.toVersion == latest.latestVersion, !latest.downloadable {
            lifecycleErrors[id] = ProductHubCatalogue.unavailableReason(latest)
            return false
        }
        operations[id] = .updating
        lifecycleErrors[id] = nil
        let epoch = catalogueEpoch
        let islandToken = beginIslandOperation(id)
        defer {
            if epoch == catalogueEpoch { operations[id] = nil }
            ModulaToastCenter.shared.endSession(id: "module.\(id)", token: islandToken)
        }
        let verb = preview.isDowngrade ? "downgrade" : "update"
        do {
            let binding = try await session(for: epoch)
            // The review sheet fetched this plan moments ago and the user
            // consented to exactly it; re-fetching it here cost a round trip
            // on every switch. The server still enforces the lock
            // (packageLockSha256 below), so a changed plan is still rejected.
            // Without a reviewed plan, fetch and compare as before.
            let discovered: PackageInstallPlan?
            if let approvedPlan {
                discovered = approvedPlan
            } else {
                discovered = try await preparePackagePlan(id, version: preview.toVersion)
            }
            try await checkSession(binding, epoch: epoch)
            guard discovered?.lockSha256 == approvedPlan?.lockSha256 else {
                lifecycleErrors[id] = "The package download plan changed. Review its size and dependencies again."
                return false
            }
            guard preview.reviewedBy == binding else { throw APIError.accountChanged }
            guard preview.moduleId == id, preview.allowed, preview.blockers.isEmpty else { throw APIError.invalidResponse }
            try validateOffer(id, version: preview.toVersion, plan: approvedPlan, binding: binding)
            let issued = try await client.switchModuleVersion(
                id, version: preview.toVersion, approvedPermissions: preview.requiresConsent,
                acknowledgeDowngradeRisk: preview.dataSchemaOlder, idempotencyKey: Self.key("version", id),
                packageLockSha256: approvedPlan?.lockSha256,
                cachedPublicDigests: approvedPlan?.reusedDigests ?? [], expectedAccount: binding)
            try await checkSession(binding, epoch: epoch)
            // The registry must issue the descriptor the user confirmed, byte for byte.
            guard let issued, issued.computedSha256 == issued.descriptorSha256,
                  issued.descriptorSha256 == preview.descriptor.descriptorSha256 else {
                throw InstallDescriptorVerificationError.digestMismatch
            }
            verifiedDescriptors[id] = issued
            let target = preview.toVersion
            let settled = try await settle(id, binding: binding, epoch: epoch, enableIfDisabled: true) { $0?.isRunnable == true && $0?.version == target }
            try await checkSession(binding, epoch: epoch)
            if settled {
                if let approvedPlan { packagePlans[id] = approvedPlan }
                await activateVerifiedFrontend(id)
                try await checkSession(binding, epoch: epoch)
                if let approvedPlan {
                    guard accountID != nil, packageInstallMatches(plan: approvedPlan, moduleID: id) else {
                        lifecycleErrors[id] = "The signed update could not be activated on this device. Its previous verified content remains available."
                        return false
                    }
                }
            }
            await loadVersions(id)
            return epoch == catalogueEpoch && settled
        } catch let error as InstallDescriptorVerificationError {
            guard epoch == catalogueEpoch else { return false }
            lifecycleErrors[id] = error.errorDescription
            await refreshInstallations()
            return false
        } catch {
            guard epoch == catalogueEpoch else { return false }
            lifecycleErrors[id] = Self.message(error, verb: verb)
            await refreshInstallations()
            return false
        }
    }

    enum UninstallResult: Equatable {
        case removed
        case needsStepUp(idempotencyKey: String)
        case failed
    }

    @discardableResult
    func uninstall(_ id: String) async -> Bool {
        if case .removed = await uninstall(id, choice: .keepData, confirmDelete: false) { return true }
        return false
    }

    func uninstall(
        _ id: String,
        choice: ModuleUninstallChoice,
        confirmDelete: Bool,
        idempotencyKey: String? = nil
    ) async -> UninstallResult {
        if product(id)?.betaClassification == "local-development" {
            return uninstallLocalDevelopment(id) ? .removed : .failed
        }
        guard operations[id] == nil else { return .failed }
        operations[id] = .uninstalling
        lifecycleErrors[id] = nil
        let epoch = catalogueEpoch
        let islandToken = beginIslandOperation(id)
        defer {
            if epoch == catalogueEpoch { operations[id] = nil }
            ModulaToastCenter.shared.endSession(id: "module.\(id)", token: islandToken)
        }
        do {
            let binding = try await session(for: epoch)
            if let activation, let accountID,
               WebGameSessionPins.shared.contains(activation.store.moduleRoot(accountID: accountID, moduleId: id)) {
                throw ModuleActivationError.activeSession
            }
            pendingDeletes[id] = nil
            let key = idempotencyKey ?? Self.key("uninstall", id)
            let outcome = await ModuleUninstallFlow(client: client, expectedAccount: binding).requestUninstall(
                moduleID: id,
                choice: choice,
                confirmDelete: confirmDelete,
                idempotencyKey: key
            )
            try await checkSession(binding, epoch: epoch)
            switch outcome {
            case .succeeded:
                return await finishUninstall(id, binding: binding, epoch: epoch)
            case .needsPasswordStepUp:
                pendingDeletes[id] = (key, binding)
                return .needsStepUp(idempotencyKey: key)
            case .failed(let message):
                lifecycleErrors[id] = message
                await refreshInstallations()
                return .failed
            case .cancelled, .passwordRejected, .rateLimited, .unavailable, .stillRequiresStepUp,
                 .needsTOTP, .needsSignInAgain:
                await refreshInstallations()
                return .failed
            }
        } catch {
            guard epoch == catalogueEpoch else { return .failed }
            lifecycleErrors[id] = Self.message(error, verb: "remove")
            await refreshInstallations()
            return .failed
        }
    }

    /// After the step-up sheet confirms a password or TOTP code: one step-up, then one
    /// deleteData retry. If that retry still requires step-up, `needsPasswordStepUp` is
    /// returned so the sheet can re-prompt once. A failure after that re-prompt stops
    /// with the still-installed error. A 409 from password step-up returns `needsTOTP`.
    /// Neither password nor TOTP returns `needsSignInAgain`; the module stays installed.
    func completeDeleteDataAfterStepUp(
        _ id: String,
        credential: ModuleStepUpCredential,
        idempotencyKey: String,
        isReprompt: Bool = false
    ) async -> ModuleUninstallOutcome {
        guard operations[id] == nil else { return .failed("This module is already being updated. Try again in a moment.") }
        operations[id] = .uninstalling
        lifecycleErrors[id] = nil
        let epoch = catalogueEpoch
        let islandToken = beginIslandOperation(id)
        defer {
            if epoch == catalogueEpoch { operations[id] = nil }
            ModulaToastCenter.shared.endSession(id: "module.\(id)", token: islandToken)
        }
        guard let pending = pendingDeletes[id], pending.key == idempotencyKey,
              await client.isCurrent(pending.binding), epoch == catalogueEpoch else {
            return .failed(APIError.accountChanged.userFacingMessage)
        }
        let binding = pending.binding
        let outcome = await ModuleUninstallFlow(client: client, expectedAccount: binding).submitStepUpAndRetryDelete(
            moduleID: id,
            credential: credential,
            confirmDelete: true,
            idempotencyKey: idempotencyKey,
            isReprompt: isReprompt
        )
        guard await client.isCurrent(binding), epoch == catalogueEpoch else {
            return .failed(APIError.accountChanged.userFacingMessage)
        }
        switch outcome {
        case .succeeded:
            pendingDeletes[id] = nil
            let removed = await finishUninstall(id, binding: binding, epoch: epoch)
            return removed == .removed ? .succeeded : .failed("The module was uninstalled on the server, but this device couldn’t finish removing it. Pull to refresh and try again.")
        case .passwordRejected, .rateLimited, .unavailable, .needsPasswordStepUp, .needsTOTP, .needsSignInAgain:
            await refreshInstallations()
            return outcome
        case .stillRequiresStepUp(let message), .failed(let message):
            lifecycleErrors[id] = message
            await refreshInstallations()
            return outcome
        case .cancelled:
            lifecycleErrors[id] = ModuleUninstallFlow.cancelledNotice
            await refreshInstallations()
            return outcome
        }
    }

    private func finishUninstall(_ id: String, binding: GreenfieldClient.AccountBinding, epoch: UUID) async -> UninstallResult {
        do {
            let removed = try await settle(id, binding: binding, epoch: epoch, enableIfDisabled: false) { $0 == nil || $0?.isPresent == false }
            try await checkSession(binding, epoch: epoch)
            if removed, let activation, let accountID {
                try activation.store.removeModule(accountID: accountID, moduleId: id)
            }
            if removed, product(id)?.productKind == "theme", downloadedThemeEntry(id) != nil {
                try appearance?.removeDownloadedTheme(id: id)
            }
            restoreLocalDevelopmentInstallations()
            return removed ? .removed : .failed
        } catch {
            guard epoch == catalogueEpoch else { return .failed }
            lifecycleErrors[id] = Self.message(error, verb: "remove")
            await refreshInstallations()
            return .failed
        }
    }

    /// Development packages live in this device's cache. Removing one must not ask GreenField
    /// to delete an installation it never recorded.
    private func uninstallLocalDevelopment(_ id: String) -> Bool {
        guard operations[id] == nil else { return false }
        operations[id] = .uninstalling
        lifecycleErrors[id] = nil
        let islandToken = beginIslandOperation(id)
        defer {
            operations[id] = nil
            ModulaToastCenter.shared.endSession(id: "module.\(id)", token: islandToken)
        }
        guard let activation else {
            lifecycleErrors[id] = "Couldn’t remove the module. Try again."
            return false
        }
        let account = accountID ?? "local-dev"
        do {
            try checkLocalDevelopmentSlots(id, account: account, store: activation.store)
            try activation.removeLocalModule(accountID: account, moduleId: id)
            installations[id] = nil
            rememberGrants([], moduleId: id)
            return true
        } catch {
            lifecycleErrors[id] = "Couldn’t remove the module. Try again."
            return false
        }
    }

    /// Polls the per-module installation descriptor until `done` holds, with
    /// exponential back-off from `settlePollInterval` (doubled each poll,
    /// capped at 2.4 s). An installation that lands disabled is enabled once;
    /// failure states end the wait with an error. The descriptor carries no
    /// lifecycle failure state, so a not-enabled install — and any failed or
    /// unusable descriptor fetch — is resolved against the full installed
    /// list, exactly as before; the common path (install settles in a few
    /// polls) never fetches the full list at all.
    private func settle(_ id: String, binding: GreenfieldClient.AccountBinding, epoch: UUID,
                        enableIfDisabled: Bool, until done: (ModuleInstallation?) -> Bool) async throws -> Bool {
        var enableRequested = false
        var delay = settlePollInterval
        for attempt in 0..<settleAttempts {
            if attempt > 0 {
                try await Task.sleep(for: delay)
                delay = min(delay + delay, .milliseconds(2400))
            }
            try await checkSession(binding, epoch: epoch)
            var current: ModuleInstallation?
            var needsList = false
            do {
                let descriptor = try await client.installedDistributionDescriptor(id, expectedAccount: binding)
                try await checkSession(binding, epoch: epoch)
                current = Self.installation(fromDescriptor: descriptor, moduleId: id)
                if let current {
                    installations[id] = current
                    restoreLocalDevelopmentInstallations()
                    if done(current) { return true }
                } else {
                    needsList = true
                }
            } catch APIError.rejected(404, _) {
                // Older servers can lack this endpoint. Only the installed
                // list can distinguish that from a completed removal.
                try await checkSession(binding, epoch: epoch)
                needsList = true
            } catch {
                try await checkSession(binding, epoch: epoch)
                needsList = true
            }
            if needsList || current?.needsEnable == true {
                let items = try await client.installedModules(expectedAccount: binding)
                try await checkSession(binding, epoch: epoch)
                installations = Dictionary(items.map { ($0.moduleId, $0) }, uniquingKeysWith: { first, _ in first })
                restoreLocalDevelopmentInstallations()
                let listed = installations[id]
                if done(listed) { return true }
                if listed?.status == "failed" || listed?.status == "incompatible" || listed?.status == "quarantined" {
                    lifecycleErrors[id] = "The module couldn’t be set up (\(listed?.status ?? "failed")). Try again."
                    return false
                }
                if enableIfDisabled, listed?.needsEnable == true, !enableRequested {
                    enableRequested = true
                    try await client.enableModule(id, idempotencyKey: Self.key("enable", id), expectedAccount: binding)
                    try await checkSession(binding, epoch: epoch)
                }
            }
        }
        lifecycleErrors[id] = "This is taking longer than usual. Pull to refresh in a moment."
        return false
    }

    /// The per-module installation descriptor as a `ModuleInstallation`, for
    /// settle polling. `enabled` maps to `enabled` / `installedDisabled`; the
    /// descriptor carries no lifecycle failure state. Returns nil when the
    /// descriptor is not for this module.
    private nonisolated static func installation(fromDescriptor descriptor: JSONValue, moduleId: String) -> ModuleInstallation? {
        guard descriptor["moduleId"]?.string == moduleId, descriptor["enabled"]?.bool != nil else { return nil }
        return ModuleInstallation(
            moduleId: moduleId,
            status: descriptor["enabled"]?.bool == true ? "enabled" : "installedDisabled",
            version: descriptor["currentRelease"]?["version"]?.string
        )
    }

    /// The installed descriptor must prove the reviewed plan's exact
    /// release before any bytes download: enabled, launch-eligible,
    /// approved review, same signature and statement, verified publisher,
    /// not revoked, and the plan's artifact immutable and required
    /// offline. One check for module, panel and theme; only a theme has
    /// no frontend digest to bind.
    private func verifiedInstalledRelease(
        _ id: String, root: PackageInstallPlan.Package, version: String,
        requireFrontend: Bool
    ) async throws -> (installed: JSONValue, frontendDigest: String?) {
        let installed = try await client.installedDistributionDescriptor(id)
        let release = installed["currentRelease"]
        guard installed["moduleId"]?.string == id,
              installed["enabled"]?.bool == true,
              installed["launchEligible"]?.bool == true,
              installed["permissionReview"]?["status"]?.string == "approved",
              release?["releaseId"]?.string == root.releaseID,
              release?["moduleId"]?.string == id,
              release?["version"]?.string == version,
              installed["permissionReview"]?["releaseId"]?.string == root.releaseID,
              release?["signature"]?["algorithm"]?.string == "Ed25519",
              release?["signature"]?["keyId"]?.string == root.signatureKeyID,
              release?["signature"]?["statementDigest"]?.string == root.statementDigest,
              release?["trust"]?["verified"]?.bool == true,
              release?["trust"]?["signatureState"]?.string == "verified",
              release?["trust"]?["publisherVerified"]?.bool == true,
              release?["revoked"]?.bool == false,
              let artifact = release?["artifacts"]?.array?.first(where: {
                  $0["digest"]?.string == root.sha256 &&
                  $0["contentType"]?.string == root.mediaType &&
                  Int64($0["size"]?.number ?? -1) == root.compressedBytes &&
                  $0["immutable"]?.bool == true &&
                  $0["requiredForOfflineLaunch"]?.bool == true
              }),
              artifact["access"]?.string == (root.sharing == "public-immutable" ? "public" : "installation") else {
            throw ModuleActivationError.untrusted
        }
        let frontendDigest = release?["frontendDigest"]?.string
        if requireFrontend {
            guard let frontendDigest, InstallDescriptorVerifier.isHex64(frontendDigest) else {
                throw ModuleActivationError.untrusted
            }
        }
        return (installed, frontendDigest)
    }

    /// The Theme Hub caller: reviewed plan → descriptor proof → verified
    /// download → theme archive verifier → AppearanceStore. The plan
    /// parser already required trust verified / publisher verified / not
    /// revoked / Ed25519, and the descriptor re-proves it, so those facts
    /// pass through — no second trust source. Installing never applies;
    /// an update waits as pending until the person chooses it.
    private func installVerifiedTheme(_ id: String, version: String) async {
        let epoch = catalogueEpoch
        guard let appearance, let plan = packagePlans[id], let root = plan.package(id),
              root.category == "theme" else {
            lifecycleErrors[id] = "Review this theme’s package plan before downloading it."
            return
        }
        do {
            try validateSupportedPackagePlan(plan, moduleID: id)
            guard root.version == version else { throw ModuleActivationError.untrusted }
            _ = try await verifiedInstalledRelease(id, root: root, version: version, requireFrontend: false)
            let archive = try await client.downloadVerifiedArtifact(
                ref: root.downloadRef, expectedSha256: root.sha256,
                maximumBytes: WebGamePackage.maximumCompressedBytes)
            let package = try ThemeContentPackage(archive: archive, expectedSha256: root.sha256)
            guard epoch == catalogueEpoch else { return }
            try appearance.installDownloadedTheme(
                data: package.themeJSON, expectedSHA256: package.themeSHA256,
                expectedID: root.id, expectedVersion: root.version,
                trustVerified: true, revoked: false)
            lifecycleErrors[id] = nil
        } catch {
            guard epoch == catalogueEpoch else { return }
            lifecycleErrors[id] = "The verified theme package could not be downloaded and validated."
        }
    }

    /// Cache-first activation of a verified Product UI frontend. Bundled RN modules stay
    /// runnable if no frontend artifact is published.
    func activateVerifiedFrontend(_ id: String, accountID: String? = nil) async {
        let epoch = catalogueEpoch
        guard let activation else { return }
        let installation = installations[id]
        let version = installation?.version ?? product(id)?.latestVersion
        guard let version else { return }
        let descriptor = verifiedDescriptors[id].flatMap { $0.version == version ? $0 : nil }
        let registryProduct = product(id)?.betaClassification != "local-development"
        let isWebGame = product(id)?.productKind == "game" && registryProduct
        if product(id)?.productKind == "theme" {
            // A theme has no frontend and no cached module release.
            guard accountID ?? self.accountID != nil else { return }
            await installVerifiedTheme(id, version: version)
            return
        }
        if product(id)?.productKind == "panel",
           !Self.hasReviewedPanelPlan(packagePlans[id], moduleID: id) {
            // B1: a panel is only ever staged from a reviewed
            // panel-category plan, through the descriptor proof and
            // PanelContentPackage below — never frontend-only from the
            // hosted/descriptor bytes the module path accepts. Plans
            // are ephemeral, so permission approval, a plan-less
            // update or version switch, and detail open with no plan
            // all land here. Bytes already verified as this exact
            // panel package stay exactly as they are; anything else
            // fails closed and detail offers the reviewed redownload
            // (needsReviewedRedownload), instead of staging a panel
            // the surface must then refuse with no way back.
            guard let account = accountID ?? self.accountID else { return }
            if let cached = activation.active(accountID: account, moduleId: id),
               !Self.needsReviewedRedownload(productKind: "panel",
                                             installedVersion: version, cached: cached),
               (try? activation.store.frontendData(for: cached)) != nil {
                lifecycleErrors[id] = nil
            } else {
                lifecycleErrors[id] = "Review this panel’s package plan before downloading it."
            }
            return
        }
        var hosted: HostedModuleFrontend?
        if registryProduct, let fetched = try? await client.installedProductFrontend(id),
           fetched.productId == id, fetched.version == version {
            hosted = fetched
        }
        guard epoch == catalogueEpoch, let account = accountID ?? self.accountID else { return }
        var gameSha256: String?
        var runtimePackage: PackageInstallPlan.Package?
        var gameReleaseID: String?
        var gameFrontendSha256: String?
        var gameGrants: [String] = []
        var modulePackage: PackageInstallPlan.Package?
        var moduleReleaseID: String?
        var moduleFrontendSha256: String?
        var moduleGrants: [String] = []
        if let plan = packagePlans[id], let root = plan.package(id),
           root.category == "module" || root.category == "panel" {
            do {
                try validateSupportedPackagePlan(plan, moduleID: id)
                guard root.version == version else { throw ModuleActivationError.untrusted }
                let verified = try await verifiedInstalledRelease(
                    id, root: root, version: version, requireFrontend: true)
                guard let frontendDigest = verified.frontendDigest else {
                    throw ModuleActivationError.untrusted
                }
                modulePackage = root
                moduleReleaseID = root.releaseID
                moduleFrontendSha256 = frontendDigest
                moduleGrants = verified.installed["permissionReview"]?["effectiveCapabilities"]?.array?.compactMap(\.string) ?? []
            } catch {
                lifecycleErrors[id] = "The signed release is not eligible to launch. Review its package plan again."
                return
            }
        }
        if isWebGame {
            do {
                let installation = try await client.installedDistributionDescriptor(id)
                let release = installation["currentRelease"]
                guard installation["moduleId"]?.string == id,
                      installation["enabled"]?.bool == true,
                      installation["launchEligible"]?.bool == true,
                      installation["permissionReview"]?["status"]?.string == "approved",
                      let releaseID = release?["releaseId"]?.string,
                      installation["permissionReview"]?["releaseId"]?.string == releaseID,
                      release?["releaseId"]?.string == releaseID,
                      release?["moduleId"]?.string == id,
                      release?["version"]?.string == version,
                      let packageDigest = release?["packageDigest"]?.string,
                      InstallDescriptorVerifier.isHex64(packageDigest),
                      let frontendDigest = release?["frontendDigest"]?.string,
                      InstallDescriptorVerifier.isHex64(frontendDigest),
                      release?["signature"]?["algorithm"]?.string == "Ed25519",
                      release?["trust"]?["verified"]?.bool == true,
                      release?["trust"]?["signatureState"]?.string == "verified",
                      release?["revoked"]?.bool == false,
                      let artifacts = release?["artifacts"]?.array,
                      let game = artifacts.first(where: { $0["artifactId"]?.string == "release:\(releaseID):web-game" &&
                          $0["kind"]?.string == "asset" && $0["requiredForOfflineLaunch"]?.bool == true &&
                          $0["access"]?.string == "installation" && $0["immutable"]?.bool == true }),
                      let digest = game["digest"]?.string, InstallDescriptorVerifier.isHex64(digest),
                      PackageMediaCompatibility.gubicInstalledArtifactMediaTypes
                        .contains(game["contentType"]?.string ?? "") else {
                    throw ModuleActivationError.untrusted
                }
                if let plan = packagePlans[id] {
                    guard let root = plan.package(id), root.category == "game-content",
                          root.releaseID == releaseID, root.version == version, root.sha256 == digest,
                          let runtime = plan.packages.first(where: { root.dependencies.contains($0.id) && $0.category == "web-runtime" }),
                          plan.packages.filter({ root.dependencies.contains($0.id) && $0.category == "web-runtime" }).count == 1 else {
                        throw ModuleActivationError.untrusted
                    }
                    runtimePackage = runtime
                }
                if let descriptor, (descriptor.registryReleaseId != releaseID ||
                    descriptor.artifactSha256 != packageDigest || descriptor.frontendSha256 != frontendDigest) {
                    throw ModuleActivationError.untrusted
                }
                gameReleaseID = releaseID
                gameFrontendSha256 = frontendDigest
                gameGrants = installation["permissionReview"]?["effectiveCapabilities"]?.array?.compactMap(\.string) ?? []
                gameSha256 = digest
                if packagePlans[id] == nil {
                    let shared = SharedWebRuntimeStore(moduleCacheRoot: activation.store.root)
                    let cachedDigests = shared.installedDigests().filter { (try? shared.verifiedEngine(sha256: $0)) != nil }
                    do {
                        let plan = try await client.packageInstallPlan(id, version: version, cachedPublicDigests: cachedDigests)
                        try validateSupportedPackagePlan(plan, moduleID: id)
                        guard let root = plan.package(id), root.sha256 == digest,
                              let runtime = plan.packages.first(where: { root.dependencies.contains($0.id) && $0.category == "web-runtime" }),
                              let cached = activation.active(accountID: account, moduleId: id),
                              cached.version == version, cached.gameSha256 == digest,
                              cached.runtimeSha256 == runtime.sha256,
                              (try? shared.verifiedEngine(sha256: runtime.sha256)) != nil else {
                            lifecycleErrors[id] = "Review this game’s package download plan before installing its runtime."
                            return
                        }
                        guard epoch == catalogueEpoch else { return }
                        packagePlans[id] = plan
                        runtimePackage = runtime
                    } catch APIError.rejected(404, "NOT_FOUND") {
                        // Older self-contained games use the existing release contract.
                    }
                }
            } catch {
                lifecycleErrors[id] = "The game release descriptor could not be verified."
                return
            }
        }
        let declaredSha = gameFrontendSha256
            ?? moduleFrontendSha256
            ?? VerifiedFrontendSelection.normalized(descriptor?.frontendSha256)
            ?? VerifiedFrontendSelection.normalized(hosted?.sha256)
        if let declaredSha,
           let cached = activation.active(accountID: account, moduleId: id),
           cached.version == version, cached.frontendSha256 == declaredSha,
           (try? activation.store.frontendData(for: cached)) != nil,
           (!isWebGame || cached.gameSha256 == gameSha256 && cached.runtimeSha256 == runtimePackage?.sha256),
           (modulePackage == nil || (modulePackage?.category == "panel"
                ? cached.panelPackageSha256 == modulePackage?.sha256
                : cached.modulePackageSha256 == modulePackage?.sha256)) {
            lifecycleErrors[id] = nil
            if isWebGame { saveOfflineGameCatalogue() }
            return
        }
        var moduleArchive: Data?
        var bytes: Data?
        if let modulePackage {
            do {
                guard let declaredSha else { throw ModuleActivationError.untrusted }
                let archive = try await client.downloadVerifiedArtifact(
                    ref: modulePackage.downloadRef, expectedSha256: modulePackage.sha256,
                    maximumBytes: WebGamePackage.maximumCompressedBytes
                )
                let frontend: Data
                if modulePackage.category == "panel" {
                    frontend = try PanelContentPackage(
                        archive: archive, expectedSha256: modulePackage.sha256).frontend
                } else {
                    frontend = try ModuleContentPackage(
                        archive: archive, expectedSha256: modulePackage.sha256).frontend
                }
                guard VerifiedFrontendSelection.sha256(frontend) == declaredSha else {
                    throw ModuleActivationError.digestMismatch("package frontend")
                }
                moduleArchive = archive
                bytes = frontend
            } catch {
                lifecycleErrors[id] = "The verified package could not be downloaded and validated."
                return
            }
        } else {
            var artifact: Data?
            if registryProduct, let declaredSha {
                artifact = try? await client.downloadVerifiedArtifact(
                    ref: "/v1/registry/artifacts/\(declaredSha)",
                    expectedSha256: declaredSha,
                    maximumBytes: ProductUIDocument.maxBytes
                )
            }
            bytes = VerifiedFrontendSelection.choose(
                declaredSha256: declaredSha, artifact: artifact, hosted: hosted?.frontend
            )
        }
        if bytes == nil, product(id)?.betaClassification == "local-development" {
            bytes = Self.localDevFrontend(moduleId: id, version: version, roots: localDevRoots)
        }
        guard let bytes else {
            if registryProduct, declaredSha != nil {
                lifecycleErrors[id] = ModuleActivationError.digestMismatch("frontend").errorDescription
            }
            return
        }
        let digest = VerifiedFrontendSelection.sha256(bytes)
        var gameArchive: Data?
        var runtimeArchive: Data?
        if let runtimePackage {
            do {
                let shared = SharedWebRuntimeStore(moduleCacheRoot: activation.store.root)
                if (try? shared.verifiedEngine(sha256: runtimePackage.sha256)) == nil {
                    runtimeArchive = try await client.downloadVerifiedArtifact(
                        ref: runtimePackage.downloadRef, expectedSha256: runtimePackage.sha256,
                        maximumBytes: WebGamePackage.maximumCompressedBytes)
                }
            } catch {
                ModulaLog.network.error("Shared runtime artifact download failed: \(String(reflecting: error), privacy: .public)")
                lifecycleErrors[id] = "The verified shared runtime could not be downloaded."
                return
            }
        }
        if let gameSha256 {
            do {
                gameArchive = try await client.downloadVerifiedArtifact(
                    ref: packagePlans[id]?.package(id)?.downloadRef ?? "/v1/registry/artifacts/\(gameSha256)",
                    expectedSha256: gameSha256,
                    maximumBytes: WebGamePackage.maximumCompressedBytes
                )
            } catch {
                lifecycleErrors[id] = "The verified game package could not be downloaded."
                return
            }
        }
        let grants = isWebGame ? gameGrants : modulePackage != nil ? moduleGrants : descriptor?.grantedPermissions ?? []
        let manifest = ModuleManifest(
            id: id, name: product(id)?.name ?? id, version: version, runtime: isWebGame ? "web-game" : "declarative",
            entry: isWebGame ? "index.html" : "product-ui",
            permissions: Array(Set(grants + ModulePolicy.hostCapabilities(coveredBy: grants))).sorted(),
            minHostVersion: isWebGame ? ">=1.1.0" : ">=1.0.0", minBridgeVersion: "0.1.0",
            collections: ["item"]
        )
        do {
            guard epoch == catalogueEpoch else { return }
            try activation.stageVerified(
                accountID: account, moduleId: id, version: version,
                releaseId: gameReleaseID ?? moduleReleaseID ?? descriptor?.registryReleaseId ?? "\(id)@\(version)",
                frontend: bytes, frontendSha256: digest, mediaType: ProductUIDocument.mediaType,
                hostManifest: manifest, descriptor: descriptor,
                gameArchive: gameArchive, gameSha256: gameSha256,
                runtimeArchive: runtimeArchive, runtimeSha256: runtimePackage?.sha256,
                moduleArchive: modulePackage?.category == "panel" ? nil : moduleArchive,
                modulePackageSha256: modulePackage?.category == "panel" ? nil : modulePackage?.sha256,
                panelArchive: modulePackage?.category == "panel" ? moduleArchive : nil,
                panelPackageSha256: modulePackage?.category == "panel" ? modulePackage?.sha256 : nil
            )
            _ = try activation.activate(accountID: account, moduleId: id)
            if let gameReleaseID { eligibleGameReleases[id] = gameReleaseID }
            if let moduleReleaseID { eligibleModulePackageReleases[id] = moduleReleaseID }
            lifecycleErrors[id] = nil
            if isWebGame { saveOfflineGameCatalogue() }
        } catch {
            lifecycleErrors[id] = error.localizedDescription
        }
    }

    /// Permissions declared by a local development package. They are requested, not granted,
    /// until the install confirmation names them.
    func requestedLocalPermissions(_ id: String) -> [ModuleListing.Permission] {
        let version = localDevVersions[id]?.last ?? product(id)?.latestVersion
        guard let version else { return [] }
        for root in localDevRoots {
            let url = root.appendingPathComponent("\(id)/\(version)/modula.module.json")
            guard let data = try? Data(contentsOf: url),
                  let raw = try? JSONDecoder().decode(JSONValue.self, from: data),
                  let items = raw["permissions"]?.array else { continue }
            return items.compactMap { item in
                guard let permission = item["id"]?.string ?? item["permission"]?.string else { return nil }
                return ModuleListing.Permission(
                    permission: permission,
                    risk: item["risk"]?.string ?? "unknown",
                    reason: item["reason"]?.string ?? ""
                )
            }
        }
        return []
    }

    static func localDevFrontend(moduleId: String, version: String, roots: [URL]? = nil) -> Data? {
        let search = roots ?? defaultLocalDevRoots()
        for root in search {
            let url = root.appendingPathComponent("\(moduleId)/\(version)/frontend.manifest.json")
            if let data = try? Data(contentsOf: url) { return data }
        }
        return nil
    }

    /// Discovers generator/Studio output on disk. Missing registry products are added;
    /// existing registry products keep their published latestVersion.
    func mergeLocalDevModules() {
        let discovered = Self.scanLocalDevModules(roots: localDevRoots)
        var versions: [String: [String]] = [:]
        for item in discovered {
            versions[item.moduleId, default: []].append(item.version)
            if products.contains(where: { $0.moduleId == item.moduleId }) { continue }
            products.append(item.asProduct)
        }
        for (id, list) in versions {
            let unique = Array(Set(list)).sorted { ModuleVersion.isOlder($0, than: $1) }
            localDevVersions[id] = unique
            if let latest = unique.last,
               let index = products.firstIndex(where: { $0.moduleId == id && $0.betaClassification == "local-development" }) {
                products[index] = itemReplacingVersion(products[index], version: latest)
            }
        }
    }

    /// Studio projects, Debug RN imports and registry installations share the cache.
    /// A matching product identifier alone does not make a slot a Studio build.
    private static func isLocalDevelopmentBuild(_ release: ModuleCachedRelease) -> Bool {
        release.descriptor == nil && release.releaseId == "local:\(release.moduleId)@\(release.version)"
            && release.frontendMediaType == ProductUIDocument.mediaType
            && release.hostManifest.id == release.moduleId && release.hostManifest.version == release.version
            && release.hostManifest.runtime == (release.gameSha256 == nil ? "declarative" : "web-game")
            && release.modulePackageSha256 == nil && release.panelPackageSha256 == nil
            && release.runtimeSha256 == nil
    }

    private func checkLocalDevelopmentSlots(_ id: String, account: String, store: ModuleArtifactStore) throws {
        for slot in [ModuleCacheSlot.active, .previousGood, .staged] {
            let path = store.slotURL(accountID: account, moduleId: id, slot: slot)
            guard FileManager.default.fileExists(atPath: path.path) else { continue }
            guard let release = store.release(in: slot, accountID: account, moduleId: id),
                  Self.isLocalDevelopmentBuild(release) else {
                throw DeveloperModuleError.invalid(["Another installation uses this identifier. Choose a different local identifier."])
            }
        }
    }

    struct LocalRestore: Equatable {
        let account: String
        let moduleID: String
        let currentVersion: String
        let currentDigest: String
        let version: String
        let digest: String
    }

    func previousStudioBuild(_ id: String, account: String) -> LocalRestore? {
        guard accountID == account, product(id)?.betaClassification == "local-development",
              installations[id]?.isRunnable == true, operations[id] == nil,
              let activation, let current = activation.active(accountID: account, moduleId: id),
              let previous = activation.store.release(in: .previousGood, accountID: account, moduleId: id),
              Self.isLocalDevelopmentBuild(current), Self.isLocalDevelopmentBuild(previous),
              current.gameSha256 == nil, previous.gameSha256 == nil,
              current.version == installations[id]?.version,
              current.version != previous.version
        else { return nil }
        return LocalRestore(account: account, moduleID: id, currentVersion: current.version,
                            currentDigest: current.frontendSha256, version: previous.version,
                            digest: previous.frontendSha256)
    }

    /// The generic recovery path may return ACTIVE when there is no previous copy.
    /// A user-requested restore must actually switch to the exact build they saw.
    func restoreStudioBuild(_ target: LocalRestore) throws {
        let id = target.moduleID
        guard let activation, previousStudioBuild(id, account: target.account) == target,
              let previous = activation.store.release(in: .previousGood, accountID: target.account, moduleId: id)
        else { throw DeveloperModuleError.invalid(["The installation changed. Check its current version before restoring."]) }
        try checkLocalDevelopmentSlots(id, account: target.account, store: activation.store)
        let permissions = previous.hostManifest.permissions
        guard Set(permissions).isSubset(of: Set(reviewedGrants[id] ?? [])) else {
            throw ModuleActivationError.permissionReviewRequired
        }
        try verifyLocalTrust(moduleId: id, version: previous.version)
        let data = try activation.store.frontendData(for: previous)
        guard data == Self.localDevFrontend(moduleId: id, version: previous.version, roots: localDevRoots)
        else { throw ModuleActivationError.digestMismatch("previous local build") }
        let document = try ProductUIDocument.parse(data: data, productId: id, version: previous.version)
        guard SemverRange.satisfies(ModuleRuntimeController.productUIHostVersion, range: document.hostRuntimeRange),
              document.requiredCapabilities.allSatisfy(ModuleCapabilityBroker.hostSupports)
        else { throw ModuleActivationError.incompatible }
        guard let restored = try activation.rollback(accountID: target.account, moduleId: id, reason: "developer-studio"),
              restored.releaseId == previous.releaseId, restored.frontendSha256 == target.digest
        else { throw ModuleActivationError.activationHealth }
        installations[id] = ModuleInstallation(moduleId: id, status: "enabled", version: restored.version)
        rememberGrants(permissions, moduleId: id)
        lifecycleErrors[id] = nil
    }

    /// Installs a signed local development package without GreenField. This is
    /// kept separate from the registry path and never marks a QA release trusted.
    func installLocalDevelopment(_ id: String, permissions: [String], version: String? = nil) async -> Bool? {
        let chosen = version
            ?? localDevVersions[id]?.last
            ?? product(id)?.latestVersion
        lifecycleErrors[id] = nil
        guard product(id)?.betaClassification == "local-development", let chosen,
              let bytes = Self.localDevFrontend(moduleId: id, version: chosen, roots: localDevRoots) else {
            lifecycleErrors[id] = "This local build is missing. Save and check the project in Developer Studio."
            return nil
        }
        guard let activation else { return false }
        let account = accountID ?? "local-dev"
        accountID = account
        let gameArchive = localDevRoots.lazy.compactMap { root -> (Data, String)? in
            let directory = root.appendingPathComponent("\(id)/\(chosen)")
            guard let manifestData = try? Data(contentsOf: directory.appendingPathComponent("modula.product.json")),
                  let manifest = try? JSONDecoder().decode(JSONValue.self, from: manifestData),
                  manifest["gameRuntime"]?["type"]?.string == "web-mini-game",
                  manifest["gameRuntime"]?["artifact"]?["path"]?.string == "game/game.tgz",
                  let digest = manifest["gameRuntime"]?["artifact"]?["sha256"]?.string,
                  InstallDescriptorVerifier.isHex64(digest),
                  let archive = try? Data(contentsOf: directory.appendingPathComponent("game/game.tgz")) else { return nil }
            return (archive, digest)
        }.first
        let manifest = ModuleManifest(
            id: id, name: product(id)?.name ?? id, version: chosen,
            runtime: gameArchive == nil ? "declarative" : "web-game",
            entry: gameArchive == nil ? "product-ui" : "index.html", permissions: permissions,
            minHostVersion: gameArchive == nil ? ">=1.0.0" : ">=1.1.0",
            minBridgeVersion: "0.1.0", collections: ["item"]
        )
        do {
            try checkLocalDevelopmentSlots(id, account: account, store: activation.store)
            try verifyLocalTrust(moduleId: id, version: chosen)
            let frontendDigest = VerifiedFrontendSelection.sha256(bytes)
            // Reinstalling identical bytes must not destroy the previous build.
            let unchanged = activation.active(accountID: account, moduleId: id).map { active in
                gameArchive == nil && active.gameSha256 == nil && active.version == chosen
                    && active.frontendSha256 == frontendDigest && active.hostManifest.permissions == permissions
                    && (try? activation.store.frontendData(for: active)) == bytes
            } ?? false
            if !unchanged {
                try activation.stageVerified(
                    accountID: account, moduleId: id, version: chosen, releaseId: "local:\(id)@\(chosen)",
                    frontend: bytes, frontendSha256: frontendDigest, mediaType: ProductUIDocument.mediaType,
                    hostManifest: manifest, descriptor: nil,
                    gameArchive: gameArchive?.0, gameSha256: gameArchive?.1
                )
                _ = try activation.activate(accountID: account, moduleId: id)
            }
            activation.reviews.record(ModulePermissionReview(
                moduleId: id, releaseId: "local:\(id)@\(chosen)", descriptorRevision: "local",
                granted: permissions, denied: [], reviewedAt: Date()
            ))
            installations[id] = ModuleInstallation(moduleId: id, status: "enabled", version: chosen)
            rememberGrants(permissions, moduleId: id)
            return true
        } catch {
            lifecycleErrors[id] = error.localizedDescription
            return false
        }
    }

    func loadReviewedGrants() {
        guard let accountID else { return }
        let url = grantsURL(accountID)
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([String: [String]].self, from: data) else { return }
        reviewedGrants = decoded
    }

    private func rememberGrants(_ permissions: [String], moduleId: String) {
        reviewedGrants[moduleId] = permissions
        guard let accountID else { return }
        let url = grantsURL(accountID)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(reviewedGrants).write(to: url, options: .atomic)
    }

    private func grantsURL(_ accountID: String) -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let safe = accountID.replacingOccurrences(of: "/", with: "_")
        return base.appendingPathComponent("Modula/permission-grants-\(safe).json")
    }

    private func verifyLocalTrust(moduleId: String, version: String) throws {
        guard let facts = signedFacts(moduleId: moduleId, version: version) else {
            if !ModuleTrustPolicy.current.allowsUnsignedLocalPackages { throw ModuleTrustError.unsigned }
            return
        }
        try ModuleReleaseTrust.verify(
            facts: facts,
            packagedDigest: packagedDigest(moduleId: moduleId, version: version),
            artifact: nil,
            policy: .current
        )
    }

    private func signedFacts(moduleId: String, version: String) -> ModuleSignedFacts? {
        for root in localDevRoots {
            let url = root.appendingPathComponent("\(moduleId)/\(version)/signed-facts.json")
            if let data = try? Data(contentsOf: url), let facts = ModuleSignedFacts(data: data) { return facts }
        }
        return nil
    }

    private func packagedDigest(moduleId: String, version: String) -> String? {
        for root in localDevRoots {
            let url = root.appendingPathComponent("\(moduleId)/\(version)/package.sha256")
            if let text = try? String(contentsOf: url, encoding: .utf8) {
                let digest = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !digest.isEmpty { return digest }
            }
        }
        return nil
    }

    #if DEBUG
    func debugStageBadDigest(_ id: String) throws -> String {
        guard let activation, let account = accountID else { throw ModuleActivationError.wrongAccount }
        guard let active = activation.active(accountID: account, moduleId: id) else { throw ModuleActivationError.missingStaged }
        let bytes = try activation.store.frontendData(for: active)
        try activation.store.stageDeclaredDigestMismatch(
            accountID: account, moduleId: id, version: active.version,
            releaseId: "\(active.releaseId)#bad-digest", frontend: bytes,
            declaredSha256: String(repeating: "ab", count: 32), hostManifest: active.hostManifest
        )
        return "staged-bad-digest"
    }

    func debugActivateStaged(_ id: String) throws -> String {
        guard let activation, let account = accountID else { throw ModuleActivationError.wrongAccount }
        do {
            _ = try activation.activate(accountID: account, moduleId: id)
            return "activated"
        } catch {
            return activation.store.index(accountID: account, moduleId: id).lastAuditReason ?? error.localizedDescription
        }
    }

    func debugFailActivationHealth(_ id: String) throws -> String {
        guard let activation, let account = accountID else { throw ModuleActivationError.wrongAccount }
        guard let active = activation.active(accountID: account, moduleId: id) else { throw ModuleActivationError.missingStaged }
        let versions = localDevVersions[id] ?? []
        guard let next = versions.last(where: { ModuleVersion.isOlder(active.version, than: $0) }) else {
            throw ModuleActivationError.missingStaged
        }
        guard let bytes = Self.localDevFrontend(moduleId: id, version: next, roots: localDevRoots) else {
            throw ModuleActivationError.missingStaged
        }
        try verifyLocalTrust(moduleId: id, version: next)
        let manifest = ModuleManifest(
            id: id, name: product(id)?.name ?? id, version: next, runtime: "declarative",
            entry: "product-ui", permissions: [], minHostVersion: ">=1.0.0",
            minBridgeVersion: "0.1.0", collections: ["item"]
        )
        _ = try activation.installLocalPackage(
            accountID: account, moduleId: id, version: next, releaseId: "local:\(id)@\(next)",
            frontend: bytes, hostManifest: manifest, activate: false
        )
        activation.failNextActivationHealth = true
        do {
            _ = try activation.activate(accountID: account, moduleId: id)
            return "activated-unexpectedly"
        } catch {
            return activation.store.index(accountID: account, moduleId: id).lastAuditReason ?? error.localizedDescription
        }
    }
    #endif

    private func itemReplacingVersion(_ product: CatalogueProduct, version: String) -> CatalogueProduct {
        CatalogueProduct(
            moduleId: product.moduleId,
            productKind: product.productKind,
            name: product.name,
            description: product.description,
            publisherId: product.publisherId,
            publisherName: product.publisherName,
            latestVersion: version,
            status: product.status,
            installable: product.installable,
            platforms: product.platforms,
            betaClassification: product.betaClassification,
            installability: product.installability,
            presentation: product.presentation
        )
    }

    private struct LocalDevListing {
        var moduleId: String
        var version: String
        var name: String
        var description: String
        var productKind: String = "module"

        var asProduct: CatalogueProduct {
            CatalogueProduct(
                moduleId: moduleId,
                productKind: productKind,
                name: name,
                description: description,
                publisherId: "modula",
                publisherName: "modula",
                latestVersion: version,
                status: "published",
                installable: true,
                platforms: ["ios"],
                betaClassification: "local-development",
                installability: CatalogueProduct.Installability(status: "installable", reasonCode: nil, reason: nil)
            )
        }
    }

    private static func scanLocalDevModules(roots: [URL]) -> [LocalDevListing] {
        var found: [LocalDevListing] = []
        for root in roots {
            guard let modules = try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else { continue }
            for moduleDir in modules {
                guard let versions = try? FileManager.default.contentsOfDirectory(at: moduleDir, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else { continue }
                for versionDir in versions {
                    let frontend = versionDir.appendingPathComponent("frontend.manifest.json")
                    guard let data = try? Data(contentsOf: frontend),
                          let raw = try? JSONDecoder().decode(JSONValue.self, from: data),
                          let moduleId = raw["productId"]?.string,
                          let version = raw["releaseVersion"]?.string else { continue }
                    var name = moduleId
                    var description = "Local development module"
                    let sidecar = versionDir.appendingPathComponent("modula.module.json")
                    if let moduleData = try? Data(contentsOf: sidecar),
                       let moduleRaw = try? JSONDecoder().decode(JSONValue.self, from: moduleData) {
                        name = moduleRaw["name"]?.string ?? name
                        description = moduleRaw["description"]?.string ?? description
                    }
                    let productKind = FileManager.default.fileExists(atPath: versionDir.appendingPathComponent("game/game.tgz").path)
                        ? "game" : "module"
                    found.append(LocalDevListing(moduleId: moduleId, version: version, name: name,
                                                 description: description, productKind: productKind))
                }
            }
        }
        return found
    }

    private static func key(_ verb: String, _ id: String) -> String { "ios-\(verb)-\(id)-\(UUID().uuidString)" }

    static func message(_ error: Error, verb: String) -> String {
        switch error {
        case APIError.unauthenticated, APIError.rejected(401, "UNAUTHENTICATED"), APIError.rejected(401, "SESSION_EXPIRED"): "Sign in to modula to \(verb) modules."
        case APIError.rejected(_, "CAPABILITY_DISABLED"): "Installing modules is turned off on this server."
        case APIError.dependencyRejected(_, "DEPENDENCY_UNSATISFIED", let details):
            dependencyMessage(details, blocked: false)
        case APIError.dependencyRejected(_, "DEPENDENCY_BLOCKED", let details):
            dependencyMessage(details, blocked: true)
        case APIError.rejected(_, "DEPENDENCY_UNSATISFIED"):
            "This module needs other modules to be installed and enabled first. See its Dependencies section."
        case APIError.rejected(_, "DEPENDENCY_BLOCKED"):
            "Another enabled module needs this module, so it cannot be disabled yet."
        case APIError.rejected(_, "CONFLICT"), APIError.rejected(409, _): "Another change to this module is in progress. Try again shortly."
        case let api as APIError: "Couldn’t \(verb) the module. \(api.userFacingMessage)"
        default: "Couldn’t \(verb) the module. Check your connection and try again."
        }
    }

    /// Lifecycle copy for a dependency guard refusal, naming every module the
    /// server listed in the error details: for `DEPENDENCY_UNSATISFIED` the
    /// modules that must be installed and enabled first, for
    /// `DEPENDENCY_BLOCKED` the enabled dependants that must be disabled first.
    private static func dependencyMessage(_ details: [APIDependencyDetail], blocked: Bool) -> String {
        let named = details.map { detail -> String in
            guard let range = detail.versionRange, !range.isEmpty else { return detail.moduleId }
            return "\(detail.moduleId) (version \(range))"
        }
        if blocked {
            return named.map { "\($0) needs this module and is enabled, so this module cannot be disabled yet. Disable \($0) first." }
                .joined(separator: " ")
        }
        return named.map { "\($0) needs to be installed and enabled first." }.joined(separator: " ")
    }
}

@MainActor
extension AppEnvironment {
    /// Store artwork for a module from the registry listing; nil sources mean callers
    /// draw neutral placeholders. Bundled module code never supplies artwork.
    /// `product` is the caller's list item (e.g. Discover tiles); when it carries
    /// registry presentation it is used, otherwise the hub catalogue's copy is.
    func moduleArtwork(_ id: String, product: CatalogueProduct? = nil) -> ModuleArtwork {
        let item = product?.presentation != nil ? product : catalogue.product(id)
        return ModuleArtwork(listing: catalogue.listings[id], product: item)
    }
}

/// Renders a remote https image from the registry through the shared,
/// downsampling, cached pipeline (the Hub used raw `AsyncImage`, decoding
/// full-size covers per appearance). `placeholder` covers missing art,
/// loading and failures so artwork never shows a broken state.
struct ModuleArtImage<Placeholder: View>: View {
    let source: ModuleArtSource?
    var contentMode: ContentMode = .fill
    var maximumPixelSize: CGFloat = 800
    @ViewBuilder var placeholder: () -> Placeholder

    var body: some View {
        switch source {
        case .remote(let url):
            ModulaRemoteImage(url: url, cacheKey: "hub-art:\(url.absoluteString)",
                              maximumPixelSize: maximumPixelSize) { phase in
                if case .success(let image) = phase {
                    Image(uiImage: image).resizable().aspectRatio(contentMode: contentMode)
                } else {
                    placeholder()
                }
            }
        case nil:
            placeholder()
        }
    }
}

/// Product icon. No coloured shadow: an offscreen pass per icon in every
/// shelf bought nothing the artwork was not already saying.
struct ProductArtwork: View {
    let product: CatalogueProduct
    var size = 66.0
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        let art = app.moduleArtwork(product.moduleId, product: product)
        ModuleArtImage(source: art.icon, maximumPixelSize: max(192, size * 3)) { placeholder }
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.24, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: size * 0.24, style: .continuous).stroke(Color.primary.opacity(0.08), lineWidth: 0.5))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(product.name) icon")
            .accessibilityIdentifier("artwork.\(product.moduleId)")
    }

    /// Neutral placeholder used when the registry has no icon: a plain tile with the
    /// product's initial. Never module-specific art.
    private var placeholder: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                .fill(LinearGradient(colors: [baseColor, baseColor.opacity(0.78)], startPoint: .topLeading, endPoint: .bottomTrailing))
            Text(product.name.prefix(1).uppercased())
                .font(.system(size: size * 0.42, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
        }
    }

    private var baseColor: Color { Color(hex: "#343752") }
}

/// Cover art, and only cover art. Text never sits on it in the Hub: covers
/// are uncontrolled (the pale Vault Notes document made white hero text
/// half-illegible), so titles live on canvas beside or below the art.
struct ProductBackdrop: View {
    let product: CatalogueProduct
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        let art = app.moduleArtwork(product.moduleId, product: product)
        GeometryReader { proxy in
            ModuleArtImage(source: art.cover, maximumPixelSize: 1200) { placeholder(proxy.size) }
                .frame(width: proxy.size.width, height: proxy.size.height)
                .clipped()
        }
        .accessibilityHidden(true)
    }

    /// Neutral cover placeholder (no module-specific art) until the registry supplies one.
    private func placeholder(_ size: CGSize) -> some View {
        ZStack {
            Color(hex: "#171827")
            LinearGradient(colors: [app.appearance.liveAccent.opacity(0.55), .clear], startPoint: .topTrailing, endPoint: .bottomLeading)
            Circle()
                .fill(app.appearance.liveAccent.opacity(0.2))
                .frame(width: size.width * 0.8)
                .offset(x: size.width * 0.34, y: -size.height * 0.24)
            if let sprout = SproutIllustration.matching(text: "\(product.name) \(product.moduleId) \(product.productKind)") {
                SproutIllustrationView(illustration: sprout, height: min(size.height * 0.62, 220))
                    .padding(.horizontal, 28)
            }
        }
    }
}

/// Publisher name, with the seal only when the server verified the
/// publisher. This used to draw `checkmark.seal.fill` for everyone.
struct PublisherLabel: View {
    var name: String
    var verified = false
    var body: some View {
        HStack(spacing: 4) {
            Text(name)
            if verified {
                Image(systemName: "checkmark.seal.fill")
                    .accessibilityLabel("Verified publisher")
            }
        }
        .font(.caption.weight(.medium))
        .foregroundStyle(.secondary)
    }
}

/// Registry product card for surfaces outside the Hub (Search, Discover,
/// publisher). Same cell language as the Hub's: flat, honest, one state.
struct ProductCard: View {
    let product: CatalogueProduct
    let installed: Bool
    /// Find 519 coverage: set only by Search; nil everywhere else, so
    /// Hub, Discover and publisher cards are unchanged.
    var highlightQuery: String? = nil
    var action: () -> Void
    @Environment(AppEnvironment.self) private var app
    @Environment(\.modulaHeroScope) private var heroScope

    var body: some View {
        let item = ProductHubCatalogue.cardItem(
            product, installed: installed,
            installation: app.catalogue.installations[product.id])
        if let item {
            ProductHubItemCard(item: item, highlightQuery: highlightQuery, onOpen: { _ in action() })
        }
    }
}

struct ProductShelf: View {
    var title: String
    var subtitle: String? = nil
    var products: [CatalogueProduct]
    var installedIDs: Set<String>
    var action: (CatalogueProduct) -> Void

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 12) {
            ModulaSectionHeader(title: title, subtitle: subtitle)
            ForEach(products) { product in
                ProductCard(product: product, installed: installedIDs.contains(product.id)) { action(product) }
            }
        }
    }
}

/// A large product card for Discover: cover art in its own area, every word
/// below it on a flat surface. No "TODAY", no "Read story", no featured
/// claim — there is no editorial signal behind any of those words.
struct ProductHero: View {
    let product: CatalogueProduct
    var marksFeatured = true
    var action: () -> Void
    @Environment(AppEnvironment.self) private var app
    @Environment(\.colorScheme) private var scheme
    @Environment(\.modulaHeroScope) private var heroScope

    var body: some View {
        Button {
            ModulaHeroMorph.arm(ModulaHeroMorph.sourceID(scope: heroScope, kind: "product-hero", key: product.id), for: .productHub(.module(product.id, .overview)))
            action()
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                ProductBackdrop(product: product)
                    .frame(height: 190)
                    .clipped()
                HStack(spacing: 14) {
                    ProductArtwork(product: product, size: 56)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(product.name).font(.title3.bold()).foregroundStyle(.primary).lineLimit(2)
                        Text(product.displayDescription).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                        PublisherLabel(name: product.publisherName,
                                       verified: ProductHubHonesty.isVerified(trust: product.trustLevel))
                    }
                    Spacer(minLength: 6)
                    Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(.tertiary)
                }
                .padding(16)
            }
            .background(ModulaPalette.resolve(app.appearance, scheme: scheme).surface)
            .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous)
                .stroke(Color.primary.opacity(0.07), lineWidth: 0.75))
            .contentShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
            .modulaHeroSource("product-hero", key: product.id)
        }
        .buttonStyle(.modulaPress)
        .accessibilityLabel("\(product.name), \(ProductHubKinds.singular(ProductHubKinds.normalize(product.productKind)))")
        .accessibilityIdentifier(marksFeatured ? "product-hub.hero" : "product-hub.card.\(product.moduleId)")
    }
}

// MARK: - The Hub

/// One continuous place. Place, kind, search and sort are layers of one
/// session (`ProductHubSession`), not different screens: switching kind
/// crossfades content under chrome that stays put, search is a lens on the
/// shelf, a product zooms out of its exact cell into its detail, and back
/// returns to the same shelf, query, filters and scroll position because
/// this view never unmounts underneath.
///
/// Registry products and Gubic games render from one deduped item list, so
/// shelves, search and counts read the same loaded list, and a failed or
/// truncated source is said where it affects the surface. Sections earn their
/// place (`ProductHubSections`): today's small catalogue is one honest list,
/// each product once — no Featured, no Recommended, no hero carousel.
struct ProductHubView: View {
    let route: ProductHubRoute
    @Environment(AppEnvironment.self) private var app
    @Environment(\.shellChromeMetrics) private var shellChromeMetrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @AppStorage(ProductHubSpinePreferences.sideKey) private var spineSide = ProductHubSpineSide.right.rawValue
    @AppStorage(ProductHubSpinePreferences.hapticsKey) private var spineHaptics = true
    // Andrei asked for the sound effects, so the tick is on until turned
    // off in Settings > Gestures; ambient audio means the silent switch
    // still wins (see ProductHubSpineTick).
    @AppStorage(ProductHubSpinePreferences.soundsKey) private var spineSounds = true
    @State private var ownSession = ProductHubSession()
    /// Only the tab's own Hub (featured) shares the session that
    /// remembers where you left it; any other Hub gets its own, so it
    /// can never mutate the Hub underneath or need restoring. This
    /// must follow the route, not the first init: a tab root's
    /// SwiftUI state survives root route changes, so a Hub first
    /// mounted as Installed would otherwise keep that private
    /// session when the root later becomes featured — and an explicit
    /// reset of the shared session (What's New) would never reach it.
    private var session: ProductHubSession { route == .featured ? .shared : ownSession }
    @State private var gubic: GubicStore?
    @State private var gubicAccount: String??
    @State private var isSearchPresented = false
    @State private var spinePanelOpen = false
    @State private var appliedRoute: ProductHubRoute?
    /// Which shared Discover landing this mounted view has already
    /// acted on (review 6319466392); baselined at mount, so only a
    /// landing requested while it exists can move it, and only once.
    @State private var discoverLanding = ProductHubDiscoverLandingTracker(
        request: ProductHubSession.shared.discoverLandingRequest)
    /// Non-observable scroll observation (P1): frames arrive every
    /// scroll frame and invalidate nothing; the session is written
    /// only when a user scroll settles.
    @State private var scrollTracker = ProductHubScrollTracker()
    /// True until prepare() reads this identity's hint flag, so the
    /// hint can never flash for someone who already answered it.
    @State private var spineHintSeen = true

    init(route: ProductHubRoute) {
        self.route = route
    }

    private var items: [ProductHubItem] {
        ProductHubCatalogue.items(
            products: app.catalogue.products,
            // Library games ride along too: a game past the discover
            // page is still yours, and dedupe by id keeps it one item.
            games: (gubic?.allGames ?? []) + (gubic?.library ?? []).compactMap(\.game),
            installations: app.catalogue.installations,
            libraryIDs: Set((gubic?.library ?? []).map(\.gameId)))
    }

    var body: some View {
        let all = items
        let spine = spineState(all)
        ScrollViewReader { proxy in
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 20) {
                Text("Modules, games and everything else modula can do — in one place.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .id(ProductHubScrollAnchors.topTarget)
                sessionState
                chrome(all, spine: spine, proxy: proxy)
                handlesDoor
                content(all, spinePresent: spine != nil, proxy: proxy)
            }
            // Full width, normal inset only (Andrei, 2026-12-12: "the
            // width of the screen should be full width"). The district
            // reel is a notch cut into the physical edge, over this
            // shelf -- no gutter is reserved for it on either side,
            // whichever hand it is on, and turning it off changes
            // nothing about the shelf's width.
            .padding(.horizontal, ModulaLayout.contentInset)
            .padding(.top, 10)
            // Optical clearance only: RootView already reserves the
            // shell's measured chrome height as bottom scroll content
            // margin, so adding the occupied height here again would
            // leave a second bar-height of empty scroll at the end.
            // Content scrolls under the floating capsule; the last
            // section still rests clear of it. No blur band.
            .padding(.bottom, shellChromeMetrics.contentBottomInset)
            .modulaScrollsToTopOnReselect(.modules)
        }
        .coordinateSpace(name: ProductHubScrollAnchors.coordinateSpace)
        .onPreferenceChange(ProductHubScrollFrameKey.self) { frames in
            scrollTracker.frames = frames
        }
        .onScrollGeometryChange(for: ProductHubScrollGeometry.self) { geometry in
            ProductHubScrollGeometry(
                offset: (geometry.contentOffset.y + geometry.contentInsets.top).rounded(),
                topInset: geometry.contentInsets.top)
        } action: { _, geometry in
            scrollTracker.geometry = geometry
        }
        // The session hears about a scroll once, when the user's own
        // scroll settles (P1). Tracking/interacting/decelerating are
        // the finger's phases; a programmatic restore is .animating or
        // silent, so it can never record itself.
        .onScrollPhaseChange { _, phase in
            switch phase {
            case .tracking, .interacting, .decelerating:
                scrollTracker.userScrolledLocation = session.scrollLocation
            case .idle:
                if scrollTracker.userScrolledLocation != nil {
                    recordSettledScroll()
                } else if scrollTracker.geometry.offset <= 1 {
                    // A programmatic arrival at the very top (tab
                    // reselect) is a place too: it must not resurrect
                    // the anchor it just left.
                    session.recordScroll(.top, for: session.scrollLocation)
                }
            default:
                break
            }
        }
        // Outside tap dismisses the district panel (EDGE-REEL 3.3:
        // nothing is modal). Simultaneous, so the shelf keeps every
        // scroll and tap — this only closes the panel. The spine and
        // panel sit in the overlay above, so their touches never
        // reach it.
        .simultaneousGesture(TapGesture().onEnded { spinePanelOpen = false })
        .overlay {
            if let spine, !isSearchPresented {
                // Placed from the measured container and the shell's
                // occupied bottom chrome, so the notch sits where a
                // thumb is and can never reach the tab capsule.
                // Flush: side safe areas are ignored, because the cut
                // is in the physical edge, not the safe one.
                GeometryReader { geometry in
                    ProductHubDistrictSpine(
                        districts: spine.districts, currentIndex: spine.index,
                        side: spine.side, query: session.query,
                        haptics: spineHaptics, sounds: spineSounds,
                        panelOpen: $spinePanelOpen,
                        hintVisible: ProductHubSpineHintStore.shouldShow(
                            seen: spineHintSeen, districtCount: spine.districts.count),
                        onHintAnswered: answerSpineHint) { district in
                        changeLocation(all, proxy: proxy,
                                       animation: reduceMotion ? .easeInOut(duration: 0.18) : .snappy) {
                            session.select(district.place)
                            session.kind = district.kind
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity,
                           alignment: spine.side == .left ? .topLeading : .topTrailing)
                    .padding(.top, ProductHubDistricts.notchTop(
                        containerHeight: geometry.size.height,
                        bottomClearance: shellChromeMetrics.occupiedBottomHeight
                            + shellChromeMetrics.opticalClearance))
                }
                .ignoresSafeArea(edges: [.leading, .trailing])
                // Physical sides, not leading/trailing: a left-handed
                // person in an RTL language is still left-handed.
                .environment(\.layoutDirection, .leftToRight)
            }
        }
        .modulaSoftScrollEdge()
        .modulaShellPullActions { await reload() }
        .environment(\.modulaHeroScope, "hub.\(String(describing: route))")
        .navigationTitle("Product Hub")
        .navigationBarTitleDisplayMode(.large)
        .searchable(text: Binding(get: { session.query }, set: { session.query = $0 }),
                    isPresented: $isSearchPresented, prompt: "Search Product Hub")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                ModulaHeaderActionGroup {
                    Button {
                        isSearchPresented = true
                    } label: {
                        Image(systemName: "magnifyingglass")
                    }
                    .accessibilityLabel("Search Product Hub")
                    .accessibilityIdentifier("product-hub.search")
                    Menu {
                        Section("Manage") {
                            Button("Module Settings", systemImage: "gearshape") {
                                app.navigation.open(.settings(.modules(.root)))
                            }
                        }
                        Section("Developers") {
                            Button("Developer Studio", systemImage: "hammer") {
                                app.navigation.open(.developer(.studio))
                            }
                            .accessibilityIdentifier("product-hub.developer-studio")
                            // No Web Studio row: it opened 127.0.0.1, a dead
                            // link on a phone. It returns when a real hosted
                            // studio exists.
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                    }
                    .accessibilityLabel("Product Hub menu")
                }
            }
        }
        .accessibilityIdentifier("product-hub")
        .modulaCanvas()
        .onAppear {
            prepare()
            handlePendingDiscoverLanding(proxy: proxy)
        }
        // A tab root can change route under the same mounted view;
        // the new route must be applied, not the first one kept. A
        // landing requested while another route was showing (What's
        // New bumps the shared session, then opens featured) is
        // consumed here, after prepare() — and an ordinary route
        // change with no new request consumes nothing.
        .onChange(of: route) {
            prepare()
            handlePendingDiscoverLanding(proxy: proxy)
        }
        // The panel never outlives the state it named.
        .onChange(of: session.place) { spinePanelOpen = false }
        // The shared request directly, never the current session's:
        // the session follows the route, so its counter changes on a
        // plain session swap too (review 6319466392).
        .onChange(of: ProductHubSession.shared.discoverLandingRequest) {
            handlePendingDiscoverLanding(proxy: proxy)
        }
        .onChange(of: session.kind) { spinePanelOpen = false }
        .onChange(of: session.query) { spinePanelOpen = false }
        .onChange(of: isSearchPresented) { spinePanelOpen = false }
        .task(id: app.auth.account?.accountId) {
            prepare()
            await loadGubic()
        }
        }
    }

    // MARK: Per-district scroll anchors (POLISH-SELECTION P1)

    /// An explicit unfiltered-Discover landing (What's New), acted
    /// on once and only for featured: search and the district panel
    /// close and the shelf returns to the top, where the Handles
    /// door is. One frame for the cleared shelf to lay out first, no
    /// scroll animation of its own. No new request — an ordinary
    /// return to featured, a search route arriving — does nothing,
    /// so the district anchor and the search field keep their say.
    private func handlePendingDiscoverLanding(proxy: ScrollViewProxy) {
        guard discoverLanding.consume(
            request: ProductHubSession.shared.discoverLandingRequest,
            route: route) else { return }
        spinePanelOpen = false
        isSearchPresented = false
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(16))
            var transaction = Transaction()
            transaction.animation = nil
            withTransaction(transaction) {
                proxy.scrollTo(ProductHubScrollAnchors.topTarget, anchor: .top)
            }
        }
    }

    /// One settled user scroll, recorded by item id. Anything else —
    /// a restore, a crossfade, an empty shelf — records nothing, so a
    /// stored place is never overwritten by a view that was not there.
    private func recordSettledScroll() {
        let location = session.scrollLocation
        guard scrollTracker.userScrolledLocation == location else { return }
        scrollTracker.userScrolledLocation = nil
        if let capture = ProductHubScrollAnchors.capture(
            location: location, geometry: scrollTracker.geometry,
            frames: scrollTracker.frames) {
            session.recordScroll(capture, for: location)
        }
        // A settled scroll is the person using the Hub: the spine's
        // one-time hint has had its moment and must not sit over the
        // cards they are reading (audit B12).
        answerSpineHint()
    }

    /// The one manual location change, whoever asked: spine detent or
    /// tap, panel, segment, rail, place swipe, an empty state's door.
    /// The outgoing shelf's settled place is recorded first (a scrub
    /// that interrupts a deceleration still keeps it), then the
    /// incoming district lands on its own anchor. A cancelled scrub
    /// is just a change back to the start, whose anchor no preview
    /// shelf was ever allowed to overwrite.
    private func changeLocation(_ all: [ProductHubItem], proxy: ScrollViewProxy,
                                animation: Animation?, _ mutate: () -> Void) {
        let before = session.scrollLocation
        recordSettledScroll()
        if let animation {
            withAnimation(animation) { mutate() }
        } else {
            mutate()
        }
        let location = session.scrollLocation
        guard location != before else { return }
        restoreScroll(all, location: location, proxy: proxy)
    }

    /// Land on the anchor, or honestly at the top. One frame for the
    /// new shelf to lay out, the section first so a lazy stack has
    /// realised it, then the item — no animation of the scroll itself,
    /// because the content crossfade is the transition. The token
    /// coalesces a fast scrub to its latest detent.
    private func restoreScroll(_ all: [ProductHubItem], location: String,
                               proxy: ScrollViewProxy) {
        let landing = ProductHubScrollAnchors.landing(
            anchor: session.scrollAnchors[location], sections: hubSections(all))
        scrollTracker.restoreToken += 1
        let token = scrollTracker.restoreToken
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(16))
            guard scrollTracker.restoreToken == token,
                  session.scrollLocation == location else { return }
            var transaction = Transaction()
            transaction.animation = nil
            switch landing {
            case .top:
                withTransaction(transaction) {
                    proxy.scrollTo(ProductHubScrollAnchors.topTarget, anchor: .top)
                }
            case .section(let sectionID):
                withTransaction(transaction) {
                    proxy.scrollTo(ProductHubScrollAnchors.sectionTarget(sectionID), anchor: .top)
                }
            case .item(let sectionID, let itemID):
                withTransaction(transaction) {
                    proxy.scrollTo(ProductHubScrollAnchors.sectionTarget(sectionID), anchor: .top)
                }
                try? await Task.sleep(for: .milliseconds(16))
                guard scrollTracker.restoreToken == token,
                      session.scrollLocation == location else { return }
                withTransaction(transaction) {
                    proxy.scrollTo(ProductHubScrollAnchors.itemTarget(itemID), anchor: .top)
                }
            }
        }
    }

    private func answerSpineHint() {
        guard !spineHintSeen else { return }
        spineHintSeen = true
        ProductHubSpineHintStore().markSeen(accountID: app.auth.account?.accountId)
    }

    // MARK: Chrome — stays put while content changes

    @ViewBuilder private func chrome(_ all: [ProductHubItem], spine: (districts: [ProductHubDistrict], index: Int, side: ProductHubSpineSide)?, proxy: ScrollViewProxy) -> some View {
        let yours = ProductHubSections.counted(all, place: .yours, query: "", waitingOnly: false).count
        let updates = ProductHubSections.counted(all, place: .updates, query: "", waitingOnly: false).count
        let relevant = placeItems(all)
        if let spine {
            // One control, not two: the spine is the rail stood on end,
            // so the chrome only names where you are.
            Text(spine.districts[spine.index].title)
                .font(.title3.weight(.bold))
                .accessibilityIdentifier("product-hub.district-title")
        } else {
            ModulaSegmentedControl(
                "Product Hub",
                selection: Binding(get: { session.place }, set: { place in
                    changeLocation(all, proxy: proxy,
                                   animation: reduceMotion ? nil : .snappy) { session.select(place) }
                }),
                segments: [
                    (ProductHubPlace.discover, "Discover"),
                    (ProductHubPlace.yours, yours > 0 ? "Yours \(yours)" : "Yours"),
                    (ProductHubPlace.updates, updates > 0 ? "Updates \(updates)" : "Updates"),
                ])
            .accessibilityIdentifier("product-hub.places")

            let counts = Dictionary(grouping: relevant, by: \.kind).mapValues(\.count)
            ProductHubKindRail(
                kinds: ProductHubKinds.rail(present: Set(all.map(\.kind))),
                counts: counts,
                total: relevant.count,
                selected: session.kind
            ) { kind in
                changeLocation(all, proxy: proxy,
                               animation: reduceMotion ? nil : .snappy) { session.kind = kind }
            }
        }

        if relevant.count > 1 || session.hasFilters {
            HStack(spacing: 12) {
                Menu {
                    ForEach(ProductHubSort.allCases) { sort in
                        Button {
                            session.sort = sort
                        } label: {
                            if session.sort == sort { Label(sort.title, systemImage: "checkmark") } else { Text(sort.title) }
                        }
                    }
                } label: {
                    Label("Sort: \(session.sort.title)", systemImage: "arrow.up.arrow.down")
                        .font(.subheadline.weight(.semibold))
                        .frame(minHeight: 44)
                        .contentShape(Capsule())
                }
                .accessibilityIdentifier("product-hub.sort")
                Spacer()
                if session.hasFilters {
                    Button("Clear") {
                        // Clear is not a selection (P3): silent.
                        withAnimation(reduceMotion ? nil : .snappy) { session.clearFilters() }
                    }
                    .font(.subheadline.weight(.semibold))
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("product-hub.clear-filters")
                }
            }
            .foregroundStyle(.secondary)
        }
    }

    /// The spine renders only when it can be honest: turned on, at
    /// least four real districts, the current place is one of them
    /// (Coming soon and an empty routed kind are not), and type is not
    /// at an accessibility size where the flag would cover the shelf it
    /// names. Otherwise segment + rail return, same state, same order.
    private func spineState(_ all: [ProductHubItem])
        -> (districts: [ProductHubDistrict], index: Int, side: ProductHubSpineSide)? {
        let side = ProductHubSpineSide(rawValue: spineSide) ?? .right
        guard side != .off, !session.isWaiting, !all.isEmpty,
              dynamicTypeSize < .accessibility1 else { return nil }
        let districts = ProductHubDistricts.make(
            items: all, query: session.query, gubicEnabled: GubicFeature.enabled())
        guard ProductHubDistricts.meetsMinimum(districts: districts, items: all),
              let index = ProductHubDistricts.index(of: districts, place: session.place, kind: session.kind)
        else { return nil }
        return (districts, index, side)
    }

    /// The collection counts describe: this place, under the active query
    /// and waiting filter (`ProductHubSections.counted`). Saved bookmarks
    /// and not-available records are shown in their labelled sections but
    /// never counted as yours or as catalogue.
    private func placeItems(_ all: [ProductHubItem]) -> [ProductHubItem] {
        ProductHubSections.counted(all, place: session.place, query: session.query,
                                   waitingOnly: session.waitingOnly)
    }

    // MARK: Content

    /// The sections this location renders — one derivation for the
    /// shelf and for resolving its scroll anchor, so they cannot
    /// disagree about what exists.
    private func hubSections(_ all: [ProductHubItem]) -> [ProductHubSection] {
        let scoped = session.isWaiting ? all.filter { !$0.state.isBrowsable } : all
        return ProductHubSections.make(
            items: scoped, place: session.place, kind: session.kind,
            query: session.query, sort: session.sort,
            recents: ProductHubRecents.load(), saved: ProductHubSaved.load())
    }

    @ViewBuilder private func content(_ all: [ProductHubItem], spinePresent: Bool, proxy: ScrollViewProxy) -> some View {
        let catalogueLoading = app.catalogue.loading && app.catalogue.products.isEmpty
        if catalogueLoading && all.isEmpty {
            ModulaLoadingState(title: "Loading Product Hub…")
        } else if let error = app.catalogue.error, all.isEmpty {
            ModulaErrorState(message: error) { Task { await reload() } }
        } else {
            let sections = hubSections(all)
            if sections.isEmpty {
                emptyState(all, spinePresent: spinePresent, proxy: proxy)
                    .modifier(placeSwipe(all, spinePresent: spinePresent, proxy: proxy))
                    .transition(contentTransition)
            } else {
                ForEach(sections) { section in
                    LazyVStack(alignment: .leading, spacing: 10) {
                        // The selected district already names its shelf above the sort control.
                        if !spinePresent || session.kind.map({ section.id == "kind." + $0 }) != true {
                            ModulaSectionHeader(title: section.title, subtitle: section.subtitle)
                        }
                        ForEach(section.items) { item in
                            ProductHubItemCard(item: item, launches: section.launches,
                                               gubicStore: gubic, showsActions: true, onOpen: open)
                                .id(ProductHubScrollAnchors.itemTarget(item.id))
                                // The card's frame, for the district's
                                // scroll anchor (P1). A background
                                // reader lays out nothing and reports
                                // into the non-observable tracker.
                                .background {
                                    GeometryReader { geometry in
                                        Color.clear.preference(
                                            key: ProductHubScrollFrameKey.self,
                                            value: [ProductHubScrollFrame(
                                                location: session.scrollLocation,
                                                sectionID: section.id, itemID: item.id,
                                                frame: geometry.frame(in: .named(ProductHubScrollAnchors.coordinateSpace)))])
                                    }
                                }
                        }
                    }
                    .accessibilityIdentifier("product-hub.section.\(section.id)")
                    // Content only, never chrome or the kind rail; see
                    // the conflict map in ProductHubLayouts.
                    .modifier(placeSwipe(all, spinePresent: spinePresent, proxy: proxy))
                    .transition(contentTransition)
                    .id(ProductHubScrollAnchors.sectionTarget(section.id))
                }
            }
            sourceNotes
            doors
        }
    }

    private func placeSwipe(_ all: [ProductHubItem], spinePresent: Bool,
                            proxy: ScrollViewProxy) -> ProductHubPlaceSwipe {
        // No animation of our own: the swipe modifier already wraps
        // the commit in its spring (or none, under Reduce Motion).
        ProductHubPlaceSwipe(place: session.place, enabled: !isSearchPresented) { place in
            changeLocation(all, proxy: proxy, animation: nil) {
                session.select(place, spinePresent: spinePresent)
            }
        }
    }

    /// Crossfade with a small rise; Reduce Motion is the fade alone.
    private var contentTransition: AnyTransition {
        reduceMotion ? .opacity : .opacity.combined(with: .offset(y: 8))
    }

    /// A source that did not arrive: failed, not deployed, or signed out
    /// while an account is present (a 401 is not an empty library).
    private func sourceMissing(_ state: GubicLoadState?) -> Bool {
        switch state {
        case .failed, .notDeployed: true
        case .signedOut: app.auth.account != nil
        default: false
        }
    }

    private var viewSourceFailed: Bool {
        ProductHubEmptyContent.sourceFailed(
            catalogue: app.catalogue.error != nil,
            games: sourceMissing(gubic?.discoverState),
            library: app.auth.account != nil && sourceMissing(gubic?.libraryState),
            place: session.place, kind: session.kind)
    }

    /// Partial failure is never dressed as completeness (review #604.4):
    /// every source that affects this surface says so where it affects it —
    /// a catalogue error even when games loaded, games missing from All /
    /// search / Yours (not only the Games kind), a failed library making
    /// Yours uncertain, and the discover page limit. Each with a retry.
    @ViewBuilder private var sourceNotes: some View {
        if let error = app.catalogue.error {
            sourceNote("Part of the Hub couldn’t be loaded, so this may be incomplete. \(error)",
                       identifier: "product-hub.catalogue.incomplete") { await reload() }
        }
        if app.catalogue.catalogueTruncated {
            Text("The server may have more products than the \(app.catalogue.products.count) shown here.")
                .font(.subheadline).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("product-hub.catalogue.truncated")
        }
        if session.kind == nil || session.kind == "game", let gubic {
            switch gubic.discoverState {
            case .notDeployed:
                sourceNote("Gubic isn’t live on this server yet, so games are missing from this list.",
                           identifier: "product-hub.games.not-deployed") { await gubic.loadDiscover() }
            case .failed(let message):
                sourceNote("Games couldn’t be loaded, so this list may be incomplete. \(message)",
                           identifier: "product-hub.games.incomplete") { await gubic.loadDiscover() }
            case .loading:
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Loading games…").font(.subheadline).foregroundStyle(.secondary)
                }
            case .loaded where gubic.allGames.count >= 100:
                Text("Showing the first 100 games the server sent; there may be more.")
                    .font(.subheadline).foregroundStyle(.secondary)
                    .accessibilityIdentifier("product-hub.games.truncated")
            default:
                EmptyView()
            }
            if app.auth.account != nil {
                switch gubic.libraryState {
                case .failed(let message):
                    sourceNote("Your games library couldn’t be loaded, so what is yours may be incomplete. \(message)",
                               identifier: "product-hub.library.incomplete") { await gubic.loadLibrary() }
                case .notDeployed:
                    sourceNote("Your games library isn’t live on this server yet.",
                               identifier: "product-hub.library.not-deployed") { await gubic.loadLibrary() }
                default:
                    EmptyView()
                }
            }
        }
    }

    private func sourceNote(_ message: String, identifier: String, retry: @escaping () async -> Void) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Label(message, systemImage: "exclamationmark.triangle")
                .font(.subheadline).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button("Try again") { Task { await retry() } }
                .font(.subheadline.weight(.semibold))
                .frame(minHeight: 44)
        }
        .accessibilityIdentifier(identifier)
    }

    /// Handles near the top of Discover (2026-12-13 visibility fix): it
    /// was a quiet row at the very end of the shelf, so nobody found it.
    /// Same real entry and screen as before, no new data and nothing for
    /// sale; shown only on unfiltered Discover, and above the catalogue
    /// so a loading or failed catalogue cannot hide it.
    @ViewBuilder private var handlesDoor: some View {
        if session.place == .discover, session.queryIsBlank, !session.isWaiting, session.kind == nil {
            HandlesProductHubEntry()
        }
    }

    /// The real doors at the end of Discover: Gubic itself when games are in
    /// view, Apps, and the work threshold. Quiet rows, not shelves.
    /// Handles moved near the top of Discover (handlesDoor).
    /// Hub shape (Andrei, 2026-12-12): Developer Studio is the work door and
    /// Forge is reserved for the real submission pipeline; Mini Apps is a
    /// separate named door, not a district, until search, counts, detail
    /// and permissions truth are unified; there is no paid Featured — no
    /// shelf here is for sale, and publisher pages are provenance.
    /// Handles is a door, not a district: districts are places and catalogue
    /// kinds with real counts, and a handle is none of those — nothing there
    /// is a catalogue item, and nothing is for sale.
    @ViewBuilder private var doors: some View {
        if session.place == .discover, session.queryIsBlank, !session.isWaiting {
            if session.kind == "game", GubicFeature.enabled() {
                NavigationLink {
                    GubicHubView(client: app.client)
                } label: {
                    doorRow(symbol: nil, title: "Open Gubic",
                            message: "Your games, lobbies, achievements and creating.")
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("product-hub.gubic")
            }
            if session.kind == nil {
                MiniAppsProductHubEntry()
                Button {
                    app.navigation.open(.developer(.studio))
                } label: {
                    doorRow(symbol: "hammer", title: "Make something for modula",
                            message: "Developer Studio — your projects, in work mode.")
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("product-hub.studio-door")
            }
        }
    }

    private func doorRow(symbol: String?, title: String, message: String) -> some View {
        HStack(spacing: 14) {
            if let symbol {
                Image(systemName: symbol).font(.title3).frame(width: 52, height: 52)
                    .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            } else {
                GubicMark(size: 52)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline).foregroundStyle(.primary)
                Text(message).font(.subheadline).foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
            }
            Spacer(minLength: 6)
            Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(.tertiary)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 21, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 21, style: .continuous))
    }

    /// Failure and filter first (ProductHubEmptyContent): no confident
    /// headline over a list that never fully arrived, and Coming soon
    /// with nothing waiting says exactly that.
    @ViewBuilder private func emptyState(_ all: [ProductHubItem], spinePresent: Bool, proxy: ScrollViewProxy) -> some View {
        let query = session.query.trimmingCharacters(in: .whitespacesAndNewlines)
        switch ProductHubEmptyContent.resolve(
            place: session.place, kind: session.kind, query: session.query,
            waitingOnly: session.isWaiting, sourceFailed: viewSourceFailed) {
        case .sourceFailed:
            VStack(spacing: 14) {
                ModulaEmptyState(
                    title: "This list couldn’t be loaded",
                    message: "Part of the Hub is missing, so modula can’t say whether anything is here yet.",
                    symbol: "exclamationmark.triangle")
                Button("Try again") { Task { await reload() } }
                    .font(.subheadline.weight(.semibold))
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("product-hub.incomplete.retry")
            }
            .frame(maxWidth: .infinity)
            .accessibilityIdentifier("product-hub.incomplete.empty")
        case .noMatches:
            // Filtered to nothing is not an empty catalogue, and says so.
            VStack(spacing: 14) {
                ModulaEmptyState(
                    title: "Nothing matches",
                    message: "Nothing in the Hub matches “\(query)” with these filters.",
                    symbol: "magnifyingglass")
                Button("Clear search and filters") { session.clearFilters() }
                    .font(.subheadline.weight(.semibold))
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("product-hub.search.clear")
            }
            .frame(maxWidth: .infinity)
            .accessibilityIdentifier("product-hub.search.empty")
        case .nothingWaiting:
            VStack(spacing: 14) {
                ModulaEmptyState(
                    title: "Nothing waiting",
                    message: session.kind.map {
                        "No \(ProductHubKinds.plural($0).lowercased()) are waiting to become available right now."
                    } ?? "Nothing is waiting to become available right now. What is published is in the Hub.",
                    symbol: "clock")
                Button("Browse the Hub") {
                    changeLocation(all, proxy: proxy,
                                   animation: reduceMotion ? nil : .snappy) { session.waitingOnly = false }
                }
                .font(.subheadline.weight(.semibold))
                .frame(minHeight: 44)
            }
            .frame(maxWidth: .infinity)
            .accessibilityIdentifier("product-hub.waiting.empty")
        case .updates:
            ModulaEmptyState(
                title: "No updates offered",
                message: "Nothing in this view has a newer version on offer right now. Products whose version is unknown, and games without update information, are not counted here.",
                symbol: "checkmark.circle")
            .accessibilityIdentifier("product-hub.updates.empty")
        case .yours:
            VStack(spacing: 14) {
                ModulaEmptyState(
                    title: session.kind.map { "No \(ProductHubKinds.plural($0).lowercased()) of yours yet" } ?? "Nothing of yours yet",
                    message: "What you install will live here, on your version, under your control.",
                    symbol: "square.and.arrow.down")
                Button("Browse the Hub") {
                    changeLocation(all, proxy: proxy,
                                   animation: reduceMotion ? nil : .snappy) {
                        session.select(.discover, spinePresent: spinePresent)
                    }
                }
                .font(.subheadline.weight(.semibold))
                .frame(minHeight: 44)
            }
            .frame(maxWidth: .infinity)
            .accessibilityIdentifier("product-hub.yours.empty")
        case .kind(let kind):
            ModulaEmptyState(
                title: "No \(ProductHubKinds.plural(kind).lowercased()) yet",
                message: ProductHubKinds.emptyMessage(kind),
                symbol: ProductHubKinds.symbol(kind))
            .accessibilityIdentifier("product-hub.kind.empty.\(kind)")
        case .hub:
            VStack(spacing: 14) {
                ModulaEmptyState(
                    title: "The Hub is empty",
                    message: "Nothing is published right now. When the first products arrive, they will live here. Handles above is the place for names, and Developer Studio is where products are made.",
                    symbol: "shippingbox",
                    illustration: .builder)
                Button("Try again") { Task { await reload() } }
                    .font(.subheadline.weight(.semibold))
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("product-hub.empty.retry")
                Button("Open Developer Studio") { app.navigation.open(.developer(.studio)) }
                    .font(.subheadline.weight(.semibold))
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("product-hub.empty.studio")
            }
            .frame(maxWidth: .infinity)
            .accessibilityIdentifier("product-hub.empty")
        }
    }

    @ViewBuilder private var sessionState: some View {
        if app.auth.busy {
            ProgressView("Restoring secure session…")
        } else if app.auth.account == nil {
            ModulaButton(title: "Sign in to modula", symbol: "person.crop.circle") { app.navigation.open(.auth(.login)) }
        }
    }

    // MARK: Routing and loading

    /// Identity first, then route (review #604.5): adopting a different
    /// account resets the session, so the route is applied on the clean
    /// session — never wiped by the adopt that follows it. Every specific
    /// route defines every layer (`ProductHubSession.apply`).
    private func prepare() {
        if session.adopt(accountID: app.auth.account?.accountId) {
            appliedRoute = nil
        }
        spineHintSeen = ProductHubSpineHintStore().isSeen(accountID: app.auth.account?.accountId)
        guard appliedRoute != route else { return }
        appliedRoute = route
        // apply() says whether this route wants the search field;
        // a route that does not (featured included) closes one left
        // presented by the route before it.
        isSearchPresented = session.apply(route)
    }

    /// Gubic data for the unified list, respecting the existing feature
    /// flag. A fresh store per identity, so one account's library can never
    /// mark another account's games as yours.
    private func loadGubic() async {
        guard GubicFeature.enabled() else { return }
        let account = app.auth.account?.accountId
        if gubic == nil || gubicAccount != account {
            gubic = GubicStore(client: app.client)
            gubicAccount = account
        }
        guard let gubic else { return }
        // Idle OR failed: revisiting the Hub retries a failed source
        // instead of keeping the failure for the session.
        func needsLoad(_ state: GubicLoadState) -> Bool {
            switch state { case .idle, .failed, .notDeployed: true; default: false }
        }
        async let discover: Void = needsLoad(gubic.discoverState) ? await gubic.loadDiscover() : ()
        async let library: Void = account != nil && needsLoad(gubic.libraryState) ? await gubic.loadLibrary() : ()
        await discover
        await library
    }

    private func reload() async {
        async let catalogue: Void = app.catalogue.load()
        if let gubic {
            async let games: Void = gubic.loadDiscover()
            async let library: Void = app.auth.account != nil ? await gubic.loadLibrary() : ()
            await games
            await library
        }
        await catalogue
    }

    private func open(_ product: CatalogueProduct) {
        // A store-page view is not a launch: recents are noted only by
        // AppEnvironment.openInstalledModule and the detail launch.
        app.navigation.open(.productHub(.module(product.id, .overview)))
    }
}


/// Chooses frontend bytes only when they are the verified release file.
/// Re-encoded JSON from the API envelope is not that file, even when it parses.
enum VerifiedFrontendSelection {
    static func normalized(_ value: String?) -> String? {
        guard let value else { return nil }
        let digest = value.lowercased()
        guard digest.count == 64, digest.allSatisfy(\.isHexDigit) else { return nil }
        return digest
    }

    static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func choose(declaredSha256: String?, artifact: Data?, hosted: Data?) -> Data? {
        guard let declared = normalized(declaredSha256) else { return nil }
        if let artifact, sha256(artifact) == declared { return artifact }
        if let hosted, sha256(hosted) == declared { return hosted }
        return nil
    }
}


extension CatalogueProduct {
    /// Registry seed rows ship internal copy ("Planned first-party module placeholder");
    /// show a short human description instead.
    var displayDescription: String {
        let lower = description.lowercased()
        if lower.contains("placeholder") || lower.contains("planned first-party") || description.isEmpty {
            // Neutral: the old copy claimed "first-party Modula" for any
            // publisher whose seed row lacked a description.
            return ""
        }
        return description
    }
}
