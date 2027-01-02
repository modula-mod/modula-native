import Foundation
import SwiftUI
import UniformTypeIdentifiers

#if DEBUG
/// Debug-only local import harness for the downloaded RN host core
/// (docs/architecture/rn-host-v1.md, "Downloaded host" section).
///
/// This is the one reachable ingestion lane, and it is deliberately not a
/// product: nothing is downloaded, signed, listed in Product Hub or
/// recorded on the server. The developer selects a bundle plus its
/// descriptor, or reviews a private .modula whose checked iOS entry
/// yields the same bounded input. The bundle enters the same
/// per-account verified cache, through the same `stageVerified` /
/// `activate` gates, that a registry release would use. Opening it goes
/// through the ordinary `ModuleRuntimeController.prepare`, so the policy
/// gate, digest re-check, prelude, per-contribution realm, bridge quotas,
/// circuit breaker and revocation all apply unchanged. The whole file is
/// `#if DEBUG`: a release binary contains no import lane, and
/// `RNContributionPolicy` would refuse a `local:` release there anyway.
///
/// Honest bounds, in code below rather than in a promise:
/// - one bundle at a time, `RNContributionPackage.maximumBundleBytes`,
///   production plain JS only (Hermes bytecode and `__DEV__` bundles are
///   refused by the shared validator), digest-exact against the
///   descriptor, iOS and bridge 0.1.0 only;
/// - at most `maximumImports` local modules per account, so the harness
///   cannot fill the device a bundle at a time;
/// - permissions are a closed subset of the RN bridge vocabulary (plus
///   `identity.userID`): no Finance-scoped action, no declarative
///   capability, no media picker, biometrics, secure storage or
///   background work, however the descriptor is written;
/// - a local import can never shadow a bundled module id or overwrite a
///   cached release that is not itself a local RN import;
/// - records are the real bridge to the real server, account-checked.
///   The server has never heard of a local module, so it may refuse
///   them; that refusal is shown, never papered over with a local fake
///   database. `settings.own` is the host-local store, namespaced by
///   account and module, deleted on uninstall and on account purge;
/// - uninstall removes the cached releases, the settings and the
///   prelude-prepared bundle. An identity switch purges every account's
///   module cache, settings and prepared bundles
///   (`ModuleArtifactStore.purgeAllAccounts`), so nothing of a local
///   import survives into the next identity.
///
/// What this does not prove: that any bundle runs. A bundle is device
/// proof only once it has mounted `ModulaContributionRoot` in its own
/// realm on a real phone, used records and settings, survived relaunch
/// and uninstalled cleanly. Apple 4.7/4.7.2 and 2.5.2 are untouched by a
/// Debug lane and still gate every downloaded release.

enum RNLocalImportError: Error, Equatable, LocalizedError {
    case descriptorTooLarge
    case descriptorInvalid(String)
    case bundledModuleID(String)
    case permissionNotAllowed(String)
    case existingReleaseNotLocal(String)
    case tooManyImports
    case notALocalImport(String)
    case bundleRefused(String)

    var errorDescription: String? {
        switch self {
        case .descriptorTooLarge:
            "The descriptor is larger than \(RNLocalImportHarness.maximumDescriptorBytes) bytes."
        case .descriptorInvalid(let field):
            "The descriptor is invalid: \(field)."
        case .bundledModuleID(let id):
            "\(id) ships in this app, so a local import can never use that id."
        case .permissionNotAllowed(let permission):
            "A local import may not declare \(permission)."
        case .existingReleaseNotLocal(let id):
            "Couldn’t verify all cached copies of \(id) as local imports. Nothing was replaced."
        case .tooManyImports:
            "At most \(RNLocalImportHarness.maximumImports) local RN modules per account. Remove one first."
        case .notALocalImport(let id):
            "\(id) is not a local RN import on this account."
        case .bundleRefused(let reason):
            "The bundle was refused: \(reason)."
        }
    }
}

/// The sidecar a developer writes next to a bundle. Exact keys, no
/// defaults: a field the harness does not know is a refusal, not a field
/// quietly ignored, because the next version of this contract must be a
/// version, not an accretion.
///
/// ```json
/// {
///   "contract": "modula.rn-local-import",
///   "contractVersion": "1",
///   "id": "digital.modula.string-book",
///   "name": "String Book",
///   "version": "0.1.0",
///   "platform": "ios",
///   "bundleSha256": "<64 lowercase hex>",
///   "bridgeVersion": "0.1.0",
///   "permissions": ["diagnostics.ready", "settings.own"],
///   "collections": ["racket", "string-job"]
/// }
/// ```
struct RNLocalImportDescriptor: Equatable, Sendable {
    static let contract = "modula.rn-local-import"
    static let contractVersion = "1"
    static let keys: Set<String> = [
        "contract", "contractVersion", "id", "name", "version", "platform",
        "bundleSha256", "bridgeVersion", "permissions", "collections",
    ]

    let id: String
    let name: String
    let version: String
    let bundleSha256: String
    let permissions: [String]
    let collections: [String]

    static func parse(_ data: Data) throws -> RNLocalImportDescriptor {
        guard data.count <= RNLocalImportHarness.maximumDescriptorBytes else {
            throw RNLocalImportError.descriptorTooLarge
        }
        guard case .object(let fields)? = try? JSONDecoder().decode(JSONValue.self, from: data),
              Set(fields.keys) == keys
        else { throw RNLocalImportError.descriptorInvalid("exact keys \(keys.sorted().joined(separator: ", "))") }
        func string(_ key: String) throws -> String {
            guard let value = fields[key]?.string else {
                throw RNLocalImportError.descriptorInvalid("\(key) must be a string")
            }
            return value
        }
        func strings(_ key: String, maximum: Int) throws -> [String] {
            guard let items = fields[key]?.array, items.count <= maximum else {
                throw RNLocalImportError.descriptorInvalid("\(key) must be an array of at most \(maximum)")
            }
            let values = items.compactMap(\.string)
            guard values.count == items.count, Set(values).count == values.count else {
                throw RNLocalImportError.descriptorInvalid("\(key) must hold unique strings")
            }
            return values
        }
        guard try string("contract") == contract,
              try string("contractVersion") == contractVersion
        else { throw RNLocalImportError.descriptorInvalid("contract must be \(contract) version \(contractVersion)") }
        // This host runs the iOS bundle on the 0.1.0 wire, exactly. A
        // bundle for another platform or bridge is refused by name
        // rather than mounted and left to fail inside Hermes.
        guard try string("platform") == RNContributionPackage.platform else {
            throw RNLocalImportError.descriptorInvalid("platform must be \(RNContributionPackage.platform)")
        }
        guard try string("bridgeVersion") == ModuleRuntimeController.bridgeVersion else {
            throw RNLocalImportError.descriptorInvalid("bridgeVersion must be \(ModuleRuntimeController.bridgeVersion)")
        }
        let id = try string("id")
        // Reverse-DNS shaped, bounded, and a single safe cache directory
        // name: no slash, no dot segment, no leading or trailing dot.
        let segments = id.split(separator: ".", omittingEmptySubsequences: false)
        guard id.count <= 128, segments.count >= 2,
              segments.allSatisfy({ segment in
                  !segment.isEmpty && segment.count <= 63
                      && segment.first.map({ $0.isASCII && ($0.isLowercase || $0.isNumber) }) == true
                      && segment.allSatisfy({ $0.isASCII && ($0.isLowercase || $0.isNumber || $0 == "-") })
                      && segment.last != "-"
              })
        else { throw RNLocalImportError.descriptorInvalid("id must be lowercase dotted segments") }
        let name = try string("name")
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, name.count <= 80,
              name.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) })
        else { throw RNLocalImportError.descriptorInvalid("name must be 1-80 printable characters") }
        let version = try string("version")
        guard SemanticVersion(version) != nil else {
            throw RNLocalImportError.descriptorInvalid("version must be MAJOR.MINOR.PATCH")
        }
        let sha256 = try string("bundleSha256")
        guard InstallDescriptorVerifier.isHex64(sha256) else {
            throw RNLocalImportError.descriptorInvalid("bundleSha256 must be 64 lowercase hex")
        }
        let permissions = try strings("permissions", maximum: 32)
        for permission in permissions
        where !RNLocalImportHarness.allowedPermissions.contains(permission)
            && !RNLocalImportHarness.isOwnRecordsPermission(permission, productId: id) {
            throw RNLocalImportError.permissionNotAllowed(permission)
        }
        // Without diagnostics.ready a surface can never leave
        // loadingModule: it would mount, ask, be refused, and die on the
        // 20 s watchdog with nothing naming the cause. Refuse it here.
        guard permissions.contains("diagnostics.ready") else {
            throw RNLocalImportError.descriptorInvalid(
                "permissions must include diagnostics.ready, or the surface can never become ready")
        }
        let collections = try strings("collections", maximum: 32)
        guard collections.allSatisfy({ collection in
            collection.count <= 64
                && collection.first.map({ $0.isASCII && $0.isLowercase }) == true
                && collection.allSatisfy({ $0.isASCII && ($0.isLowercase || $0.isNumber || $0 == "-") })
                && collection.last != "-"
        }) else { throw RNLocalImportError.descriptorInvalid("collections must be lowercase hyphenated ids") }
        return RNLocalImportDescriptor(id: id, name: name, version: version,
                                       bundleSha256: sha256, permissions: permissions,
                                       collections: collections)
    }
}

@MainActor
enum RNLocalImportHarness {
    nonisolated static let maximumDescriptorBytes = 16_384
    nonisolated static let maximumImports = 8
    /// The closed vocabulary a local import may declare: the RN bridge
    /// actions this host really executes, minus the Finance-scoped ones,
    /// plus the identity id the root props can carry. Declarative
    /// capabilities are another runtime's words and are refused here,
    /// not granted and then answered unsupported.
    nonisolated static var allowedPermissions: Set<String> {
        ModuleCapabilityBroker.rnBridgeActions
            .filter { !FinanceBridge.isScoped($0) }
            .union([ModulePolicy.identityUserID, RecordsOwn.capability])
    }

    /// A local import may also declare the exact records.own@1
    /// per-collection permissions for its OWN product id (the Debug
    /// local proof lane for the governed expansion). Loose
    /// `records:*` forms and another product's permissions are
    /// refused by the descriptor check that calls this; a permission
    /// for a collection the import does not declare parses here but
    /// expands to nothing in `RecordsOwn.expansion`.
    nonisolated static func isOwnRecordsPermission(_ permission: String, productId: String) -> Bool {
        RecordsOwn.parsePermission(permission, productId: productId) != nil
    }

    nonisolated static func isLocalRN(_ release: ModuleCachedRelease) -> Bool {
        release.frontendMediaType == RNContributionPackage.mediaType
            && release.releaseId.hasPrefix("local:rn:")
            && release.descriptor == nil && release.hostManifest.runtime == "react-native"
            && release.hostManifest.id == release.moduleId && release.hostManifest.version == release.version
            && release.modulePackageSha256 == nil && release.panelPackageSha256 == nil
            && release.gameSha256 == nil && release.runtimeSha256 == nil
    }

    /// Missing metadata and an empty slot both decode as nil. Only an absent
    /// directory is safe to treat as empty before replacing or removing files.
    private static func localSlots(accountID: String, moduleID: String,
                                   store: ModuleArtifactStore) -> [ModuleCachedRelease]? {
        var releases: [ModuleCachedRelease] = []
        for slot in [ModuleCacheSlot.active, .staged, .previousGood] {
            let directory = store.slotURL(accountID: accountID, moduleId: moduleID, slot: slot)
            guard FileManager.default.fileExists(atPath: directory.path) else { continue }
            guard let release = store.release(in: slot, accountID: accountID, moduleId: moduleID),
                  isLocalRN(release) else { return nil }
            releases.append(release)
        }
        return releases
    }

    /// This account's local imports, from the cache itself. There is no
    /// harness index file to drift from the bytes, and no other
    /// account's directory is ever read.
    static func imports(accountID: String, store: ModuleArtifactStore) -> [ModuleCachedRelease] {
        store.cachedModuleIDs(accountID: accountID)
            .compactMap { store.release(in: .active, accountID: accountID, moduleId: $0) }
            .filter(isLocalRN)
            .sorted { $0.moduleId < $1.moduleId }
    }

    /// Local modules in any cache slot, not only the active list the
    /// screen shows: a staged or previous-good local release is still
    /// bytes on the device, so it still counts against the bound.
    static func localModuleCount(accountID: String, store: ModuleArtifactStore) -> Int {
        store.cachedModuleIDs(accountID: accountID).filter { moduleID in
            [ModuleCacheSlot.active, .staged, .previousGood]
                .compactMap { store.release(in: $0, accountID: accountID, moduleId: moduleID) }
                .contains(where: isLocalRN)
        }.count
    }

    /// Imports one bundle into the account's verified cache and activates
    /// it. Re-importing the same local module replaces its release
    /// through the ordinary staged/previous-good path and keeps its
    /// `settings.own`, which is what a relaunch-persistence proof needs.
    @discardableResult
    static func importBundle(descriptorData: Data, bundleData: Data, accountID: String,
                             bundledIDs: Set<String>,
                             activation: ModuleActivationController) throws -> ModuleCachedRelease {
        let descriptor = try RNLocalImportDescriptor.parse(descriptorData)
        guard !bundledIDs.contains(descriptor.id), descriptor.id != FinanceBridge.moduleID else {
            throw RNLocalImportError.bundledModuleID(descriptor.id)
        }
        // The shared validator, before anything is written: bounded,
        // digest-exact against the descriptor, plain JS, production.
        do {
            try RNContributionPreparer.validateBundle(data: bundleData, sha256: descriptor.bundleSha256)
        } catch let error as RNContributionError {
            throw RNLocalImportError.bundleRefused(describe(error))
        }
        let store = activation.store
        guard let existing = localSlots(accountID: accountID, moduleID: descriptor.id, store: store) else {
            throw RNLocalImportError.existingReleaseNotLocal(descriptor.id)
        }
        if existing.isEmpty,
           localModuleCount(accountID: accountID, store: store) >= maximumImports {
            throw RNLocalImportError.tooManyImports
        }
        // A second import of the exact same copy should not rotate out
        // PREVIOUS_GOOD. Re-read the digest before reusing a cache hit.
        if let current = existing.first(where: { $0.slot == .active }),
           current.releaseId == "local:rn:\(descriptor.bundleSha256)",
           current.version == descriptor.version, current.hostManifest.name == descriptor.name,
           current.hostManifest.permissions == descriptor.permissions,
           current.hostManifest.collections == descriptor.collections,
           current.frontendSha256 == descriptor.bundleSha256,
           (try? store.frontendData(for: current)) == bundleData {
            return current
        }
        let manifest = ModuleManifest(
            id: descriptor.id, name: descriptor.name, version: descriptor.version,
            runtime: "react-native",
            // Not a component name: the host always mounts
            // ModulaContributionRoot, whatever a package calls its entry.
            entry: "index",
            permissions: descriptor.permissions,
            minHostVersion: ModuleRuntimeController.hostVersion,
            minBridgeVersion: ModuleRuntimeController.bridgeVersion,
            collections: descriptor.collections)
        // The release id is the bundle digest, so two different bundles
        // can never share a realm, a revocation key or a circuit-breaker
        // key, and re-importing identical bytes is the same release.
        return try activation.installLocalPackage(
            accountID: accountID, moduleId: descriptor.id, version: descriptor.version,
            releaseId: "local:rn:\(descriptor.bundleSha256)",
            frontend: bundleData, hostManifest: manifest,
            mediaType: RNContributionPackage.mediaType, descriptor: nil)
    }

    /// Uninstall: cached releases, `settings.own` and the prepared
    /// bundle, for this account and module only. A registry release is
    /// never removable from the harness. Callers close any open surface
    /// first, so no realm outlives its bytes.
    static func remove(moduleID: String, accountID: String,
                       activation: ModuleActivationController) throws {
        guard let slots = localSlots(accountID: accountID, moduleID: moduleID, store: activation.store),
              !slots.isEmpty else {
            throw RNLocalImportError.notALocalImport(moduleID)
        }
        try activation.removeLocalModule(accountID: accountID, moduleId: moduleID)
    }

    nonisolated static func describe(_ error: RNContributionError) -> String {
        switch error {
        case .empty: "the bundle is empty"
        case .tooLarge: "the bundle is over \(RNContributionPackage.maximumBundleBytes) bytes"
        case .digestMismatch: "the bundle digest does not match bundleSha256"
        case .notPlainJavaScript: "not plain JavaScript (Hermes bytecode is refused)"
        case .developmentBundle: "a __DEV__ Metro bundle; build with dev=false"
        case .notProductionMetroBundle:
            "not a production Metro bundle; build the full iOS bundle with dev=false"
        case .policyRefused: "this build does not run local RN"
        case .wrongMediaType: "wrong media type"
        case .preludeUnavailable: "the host prelude is unavailable"
        case .descriptorMismatch: "the descriptor does not bind these bytes"
        case .incompatibleRelease: "the cached release is incompatible"
        case .missingContributionRoot:
            "the bundle never names \(RNContributionPackage.componentName), the one root this host mounts"
        }
    }
}

/// A list tap can only present one destination. Removing any bytes requires
/// a second, explicit action on the confirmation alert.
struct RNLocalImportActions {
    struct Target: Identifiable {
        let release: ModuleCachedRelease
        var id: String { release.moduleId }

        @MainActor
        func isCurrent(accountID: String?, activation: ModuleActivationController) -> Bool {
            guard accountID == release.accountID,
                  let active = activation.active(accountID: accountID, moduleId: id)
            else { return false }
            return RNLocalImportHarness.isLocalRN(active)
                && active.releaseId == release.releaseId
                && active.frontendSha256 == release.frontendSha256
                && active.version == release.version
                && active.hostManifest.name == release.hostManifest.name
                && active.hostManifest.permissions == release.hostManifest.permissions
                && active.hostManifest.collections == release.hostManifest.collections
        }
    }

    var opening: Target?
    var pendingRemoval: Target?

    mutating func open(_ release: ModuleCachedRelease) {
        guard opening == nil, pendingRemoval == nil else { return }
        opening = Target(release: release)
    }

    mutating func requestRemoval(_ release: ModuleCachedRelease) {
        guard opening == nil, pendingRemoval == nil else { return }
        pendingRemoval = Target(release: release)
    }
}

/// The harness screen, reached only from Debug runtime diagnostics.
/// Plain on purpose: it is a developer tool, not a catalogue, and it
/// says so on the page.
struct RNLocalImportHarnessView: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var showingImporter = false
    @State private var status = ""
    @State private var placement: RNContributionPlacement = .module
    @State private var actions = RNLocalImportActions()
    @State private var refresh = 0

    @State private var review: StudioLocalCopy?
    @State private var reviewAccount: String?
    @State private var selectionAccount: String?
    @State private var readID: UUID?
    private var reading: Bool { readID != nil }
    @Environment(\.scenePhase) private var phase

    init(copy: StudioLocalCopy? = nil, forAccount account: String? = nil) {
        _review = State(initialValue: copy)
        _reviewAccount = State(initialValue: account)
        _placement = State(initialValue: copy.flatMap { RNContributionPlacement(rawValue: $0.placement) } ?? .module)
    }

    private var accountID: String? {
        guard !app.auth.accountChangeInFlight, let current = app.auth.account?.accountId,
              !current.isEmpty, app.runtime.accountID == current else { return nil }
        return current
    }

    @ViewBuilder private func reviewSection(imports: [ModuleCachedRelease]) -> some View {
        if let copy = review, let accountID, accountID == reviewAccount {
            Section {
                if let info = try? RNLocalImportDescriptor.parse(copy.descriptor) {
                    LabeledContent(info.name, value: info.version)
                    StudioValue(copy.placement.capitalized, info.id)
                    StudioValue("iOS bundle SHA-256", info.bundleSha256)
                    StudioValue("Requested permissions", info.permissions.joined(separator: ", "))
                    if !info.collections.isEmpty {
                        StudioValue("Record collections", info.collections.joined(separator: ", "))
                    }
                    let previous = imports.first(where: { $0.moduleId == info.id })
                    if let previous {
                        Label("Already on this iPhone · \(previous.version)", systemImage: "arrow.triangle.2.circlepath")
                        Text("Importing a changed copy replaces the local build and keeps its settings.")
                            .font(.footnote).foregroundStyle(.secondary)
                        let added = info.permissions.filter { !previous.hostManifest.permissions.contains($0) }
                        if !added.isEmpty {
                            StudioValue("New permissions", added.joined(separator: ", "))
                        }
                    }
                    Text("Unsigned code runs in this Debug app. Use a package you trust. Only import if you agree to the permissions above.")
                        .font(.footnote).foregroundStyle(.secondary)
                    Button {
                        confirm(copy, account: accountID, previous: previous, open: true)
                    } label: {
                        Label("Import and open as \(copy.placement)", systemImage: "play.circle")
                    }
                    .disabled(phase != .active || reading)
                    .accessibilityIdentifier("rn.local-import.confirm-open")
                    Button("Import only") {
                        confirm(copy, account: accountID, previous: previous, open: false)
                    }
                    .disabled(phase != .active || reading)
                    .accessibilityIdentifier("rn.local-import.confirm")
                } else {
                    Text("The iOS descriptor was refused. Check the ID, version and permissions.")
                }
                Button("Discard selection", role: .cancel) { discard() }
            } header: {
                Text("Review private package")
            } footer: {
                Text("Only this account’s test library changes. No signing request or Product Hub release is created.")
            }
        }
    }

    private func discard() {
        review = nil
        reviewAccount = nil
    }

    private func confirm(_ copy: StudioLocalCopy, account: String, previous: ModuleCachedRelease?, open: Bool) {
        guard phase == .active, !reading, account == accountID, account == reviewAccount,
              review == copy, actions.opening == nil, actions.pendingRemoval == nil,
              let info = try? RNLocalImportDescriptor.parse(copy.descriptor),
              let target = RNContributionPlacement(rawValue: copy.placement) else { return }
        guard !app.runtime.sessions.values.contains(where: { $0.manifest.id == info.id }) else {
            status = "Close the running copy before replacing it."
            return
        }
        let activation = app.moduleActivation
        let unchanged = previous.map {
            RNLocalImportActions.Target(release: $0).isCurrent(accountID: account, activation: activation)
        } ?? (activation.active(accountID: account, moduleId: info.id) == nil)
        guard unchanged else {
            status = "The installed copy changed. Check the current version and permissions before importing."
            refresh += 1
            return
        }
        do {
            let item = try RNLocalImportHarness.importBundle(
                descriptorData: copy.descriptor, bundleData: copy.bundle, accountID: account,
                bundledIDs: Set(app.runtime.manifests.map(\.id)), activation: app.moduleActivation)
            placement = target
            status = "Imported \(item.hostManifest.name) \(item.version) for local testing."
            if open { actions.open(item) }
            discard()
            refresh += 1
        } catch { status = error.localizedDescription }
    }

    private func choose(_ urls: [URL], account: String) {
        let request = UUID()
        readID = request
        let selected = placement
        Task {
            defer { if readID == request { readID = nil } }
            do {
                let copy: StudioLocalCopy
                if urls.count == 1, let file = urls.first, file.pathExtension.lowercased() == "modula" {
                    let items = try await StudioPackage.read(file)
                    guard items.count == 1, let checked = items.first?.localCopy else {
                        throw RNLocalImportError.bundleRefused("Choose a private module or panel with a three-part version and no backend.")
                    }
                    copy = checked
                } else {
                    copy = try await Task.detached(priority: .userInitiated) {
                        try StudioLocalCopy.readPair(urls, placement: selected)
                    }.value
                }
                guard !Task.isCancelled, readID == request, accountID == account else { return }
                review = copy
                reviewAccount = account
                placement = RNContributionPlacement(rawValue: copy.placement) ?? selected
            } catch {
                guard readID == request, accountID == account else { return }
                status = (error as? RNLocalImportError)?.localizedDescription
                    ?? "Couldn’t read this selection. Download the files to your iPhone and check their size and format."
            }
        }
    }

    private var imports: [ModuleCachedRelease] {
        _ = refresh
        guard let accountID else { return [] }
        return RNLocalImportHarness.imports(accountID: accountID, store: app.moduleActivation.store)
    }

    var body: some View {
        let localImports = imports
        List {
            if !status.isEmpty {
                Section("Result") {
                    Text(status).accessibilityIdentifier("rn.local-import.status")
                }
            }
            reviewSection(imports: localImports)
            Section {
                Text("Local tests are unsigned and stay off Product Hub. Use trusted files only. Record requests go to the real server and may be refused.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                if accountID == nil {
                    Text("Sign in to test a package. Switching accounts clears these local imports.")
                        .font(.footnote)
                } else {
                    Button("Choose a package or bundle pair") {
                        discard()
                        status = ""
                        selectionAccount = accountID
                        showingImporter = true
                    }
                    .disabled(reading)
                    .accessibilityIdentifier("rn.local-import.pick")
                    if reading { ProgressView("Checking the selected files…") }
                    Text("Choose a private .modula file. For a test ZIP, unzip in Files, set the placement below, then select the .jsbundle or .js and matching .json from one folder together.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            Section("Placement") {
                ModulaSegmentedControl(
                    segments: [
                        .init(id: RNContributionPlacement.module, title: "Module"),
                        .init(id: .tab, title: "Tab"),
                        .init(id: .panel, title: "Panel"),
                    ],
                    selection: $placement, accessibilityLabel: "Placement")
                .disabled(reading || review != nil)
                .accessibilityIdentifier("rn.local-import.placement")
            }
            Section("Local imports") {
                if localImports.isEmpty {
                    Text("None on this identity.").foregroundStyle(.secondary)
                }
                ForEach(localImports, id: \.moduleId) { release in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(release.hostManifest.name).font(.headline)
                        Text("\(release.moduleId) \(release.version)")
                            .font(.footnote).foregroundStyle(.secondary)
                        Text("SHA-256 \(String(release.frontendSha256.prefix(16)))… · \(release.hostManifest.permissions.count) permissions")
                            .font(.footnote).foregroundStyle(.secondary)
                        HStack {
                            Button("Open") { actions.open(release) }
                                .accessibilityIdentifier("rn.local-import.open.\(release.moduleId)")
                            Spacer()
                            Button("Uninstall", role: .destructive) { actions.requestRemoval(release) }
                                .accessibilityIdentifier("rn.local-import.remove.\(release.moduleId)")
                        }
                        // Automatic List buttons can share a row-wide tap.
                        .buttonStyle(.borderless)
                    }
                }
            }
        }
        .privacySensitive()
        .onChange(of: accountID) { _, _ in
            discard()
            status = ""
            selectionAccount = nil
            readID = nil
            showingImporter = false
            actions = RNLocalImportActions()
        }
        .navigationTitle("Local RN import")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Done") { dismiss() }
            }
        }
        .fileImporter(isPresented: $showingImporter, allowedContentTypes: [.data],
                      allowsMultipleSelection: true) { result in
            guard let accountID, selectionAccount == accountID else { return }
            selectionAccount = nil
            switch result {
            case .success(let urls): choose(urls, account: accountID)
            case .failure(let error):
                if (error as? CocoaError)?.code != .userCancelled { status = "Couldn’t open the file picker. Try again." }
            }
        }
        .sheet(item: $actions.opening) { target in
            RNLocalImportSurfaceView(target: target, placement: placement)
        }
        .alert("Uninstall local import?", isPresented: Binding(
            get: { actions.pendingRemoval != nil },
            set: { if !$0 { actions.pendingRemoval = nil } }
        ), presenting: actions.pendingRemoval) { target in
            Button("Cancel", role: .cancel) {}
            Button("Uninstall", role: .destructive) { uninstall(target) }
                .accessibilityIdentifier("rn.local-import.confirm-remove")
        } message: { target in
            Text("Remove \(target.release.hostManifest.name) \(target.release.version), its cached versions and local settings from this account? Server records will stay.")
        }
        .accessibilityIdentifier("rn.local-import.harness")
    }

    private func uninstall(_ target: RNLocalImportActions.Target) {
        guard let accountID, actions.opening == nil,
              target.isCurrent(accountID: accountID, activation: app.moduleActivation) else {
            status = "The account or import changed. Check the list before trying again."
            refresh += 1
            return
        }
        let moduleID = target.id
        // No realm outlives its bytes.
        for session in Array(app.runtime.sessions.values) where session.manifest.id == moduleID {
            app.runtime.unmount(session)
        }
        do {
            try RNLocalImportHarness.remove(moduleID: moduleID, accountID: accountID,
                                            activation: app.moduleActivation)
            status = "Uninstalled \(moduleID): cached releases, settings and the prepared bundle are gone. Server records, if any were accepted, are the server's and were not touched."
        } catch {
            status = error.localizedDescription
        }
        refresh += 1
    }
}

/// One imported contribution, opened through the ordinary runtime gates
/// in the chosen placement. A blocked session shows the host's own
/// refusal; closing the sheet unmounts the surface and tears the realm
/// down with its last surface.
private struct RNLocalImportSurfaceView: View {
    let target: RNLocalImportActions.Target
    let placement: RNContributionPlacement
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric private var textScale: Double = 1
    @State private var session: ModuleSession?
    @State private var failure: String?

    var body: some View {
        NavigationStack {
            Group {
                if let session {
                    RNContributionSurfaceView(session: session, runtime: app.runtime,
                                              onClose: { dismiss() })
                } else if let failure {
                    ContentUnavailableView {
                        Label(target.release.hostManifest.name, systemImage: "square.stack.3d.up.slash")
                    } description: {
                        Text(failure)
                    }
                } else {
                    ProgressView("Opening local import…")
                }
            }
            .navigationTitle(target.release.hostManifest.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
        }
        .onAppear {
            guard session == nil else { return }
            guard !app.auth.accountChangeInFlight,
                  app.auth.account?.accountId == target.release.accountID,
                  app.runtime.accountID == target.release.accountID else {
                failure = "The active account changed. Close this screen and check your account."
                return
            }
            guard target.isCurrent(accountID: app.runtime.accountID, activation: app.moduleActivation),
                  let prepared = app.runtime.prepare(moduleID: target.id, environment: appearance,
                                                     placement: placement) else {
                failure = "This copy is no longer active. Close this screen and select the current import or import the files again."
                return
            }
            session = prepared
        }
        .onDisappear {
            if let session { app.runtime.unmount(session) }
            session = nil
        }
        .accessibilityIdentifier("rn.local-import.surface")
    }

    /// The same environment the module route hands a contribution, so a
    /// local proof is not tested against a friendlier shell.
    private var appearance: ModuleEnvironment {
        ModuleEnvironment(colorScheme: scheme == .dark ? "dark" : "light", theme: app.appearance.theme.rawValue,
                          darkStyle: app.appearance.darkStyle.rawValue, lightStyle: app.appearance.lightStyle.rawValue, oled: app.appearance.darkStyle == .oled && scheme == .dark,
                          accent: app.appearance.liveAccentHex, fontFamily: app.appearance.fontFamily.rawValue,
                          density: app.appearance.density.rawValue, motionPersonality: app.appearance.motion.rawValue,
                          hapticIntensity: app.appearance.haptics.rawValue,
                          contrastPreference: app.appearance.contrastTransparency == .higherContrast ? "higherContrast" : "standard",
                          transparencyPreference: app.appearance.contrastTransparency == .reduceTransparency ? "reduceTransparency" : "standard",
                          iconStyle: app.appearance.iconStyle.rawValue, interfaceShape: app.appearance.interfaceShape.rawValue,
                          moduleBranding: app.appearance.moduleBranding.rawValue, reduceMotion: reduceMotion || ModulaPreferences.extraMotionReduction,
                          textScale: textScale * app.appearance.textSize.scale)
    }
}
#endif
