import Foundation

/// One read-only verification fetch on the module page (dependency state,
/// permission grants), audit 11. A failure is a state of its own: it never
/// collapses into an empty or guessed value, and it never discards the last
/// verified one — the page says "couldn't verify" and, when it has one,
/// keeps showing the last verified state under that notice.
///
/// Attempts are keyed to the module they were started for and numbered, so a
/// late answer (the page moved to another module, or a retry overtook the
/// first try) can never write over the current attempt. This is read UI
/// only: install, package-plan and permission-review gates re-verify on the
/// server and are untouched by anything here.
struct ModuleDetailFetch<Value: Equatable & Sendable>: Equatable, Sendable {
    struct Attempt: Equatable, Sendable {
        let subject: String
        let generation: Int
    }

    private(set) var subject: String?
    private(set) var lastVerified: Value?
    private(set) var failed = false
    private(set) var isLoading = false
    private var generation = 0

    /// Starts an attempt for one module. A different module starts clean —
    /// another module's verified state is never this module's.
    mutating func begin(subject: String) -> Attempt {
        if self.subject != subject {
            self.subject = subject
            lastVerified = nil
            failed = false
        }
        generation += 1
        isLoading = true
        return Attempt(subject: subject, generation: generation)
    }

    private func isCurrent(_ attempt: Attempt) -> Bool {
        subject == attempt.subject && generation == attempt.generation
    }

    mutating func succeed(_ value: Value, attempt: Attempt) {
        guard isCurrent(attempt) else { return }
        lastVerified = value
        failed = false
        isLoading = false
    }

    /// Failure keeps the last verified value; only the notice changes.
    mutating func fail(attempt: Attempt) {
        guard isCurrent(attempt) else { return }
        failed = true
        isLoading = false
    }

    /// Cancellation (the page went away) is not a failure to report.
    mutating func cancel(attempt: Attempt) {
        guard isCurrent(attempt) else { return }
        isLoading = false
    }

    func lastVerified(for subject: String) -> Value? {
        self.subject == subject ? lastVerified : nil
    }

    func failed(for subject: String) -> Bool {
        self.subject == subject && failed
    }

    func isLoading(for subject: String) -> Bool {
        self.subject == subject && isLoading
    }
}

extension ModuleDetailFetch where Value == ModuleDependencyResolution {
    /// Caller state for one declared dependency. Only a verified resolution
    /// may claim Installed / Needs install / Unavailable: no answer yet is
    /// "Checking…", a failed fetch with nothing verified — or a verified
    /// answer that omits this dependency or names a state this build does
    /// not know — is "Couldn't verify", never a local guess.
    func dependencyStateText(subject: String, moduleId: String) -> String {
        if let resolution = lastVerified(for: subject) {
            return resolution.dependencies.first { $0.moduleId == moduleId }?.stateText
                ?? "Couldn’t verify"
        }
        return failed(for: subject) ? "Couldn’t verify" : "Checking…"
    }
}

enum ModulePrimaryAction: Equatable, Sendable {
    case install
    case installing
    case open
    case update
    case updating
    case uninstalling
    case signIn
    case unavailable
    case incompatible
    case comingSoon
    /// A real record that cannot be had: revoked, quarantined or
    /// unverified. Never dressed as Coming Soon.
    case notAvailable

    var title: String {
        switch self {
        case .install: "Install"
        case .installing: "Installing"
        case .open: "Open"
        case .update: "Update"
        case .updating: "Updating"
        case .uninstalling: "Removing"
        case .signIn: "Sign in to install"
        case .unavailable: "Not on iOS yet"
        case .incompatible: "Incompatible"
        case .comingSoon: "Coming Soon"
        case .notAvailable: "Not Available"
        }
    }

    var isEnabled: Bool {
        switch self {
        case .open, .install, .update, .signIn: true
        default: false
        }
    }

    var isBusy: Bool { [.installing, .updating, .uninstalling].contains(self) }
}

/// One row of `GET /v1/modules/installed`. Only `enabled` installations can run: the
/// records API rejects every other state.
struct ModuleInstallation: Equatable, Hashable, Sendable {
    let moduleId: String
    let status: String
    let version: String?

    private static let gone: Set<String> = ["removed", "uninstalled", "notInstalled", "failed"]
    private static let transitioning: Set<String> = ["resolving", "permissionReview", "installing", "enabling", "updating", "uninstalling", "disabling"]

    var isPresent: Bool { !Self.gone.contains(status) }
    var isTransitioning: Bool { Self.transitioning.contains(status) }
    var isRunnable: Bool { status == "enabled" || status == "updateAvailable" }
    var needsEnable: Bool { status == "installedDisabled" || status == "disabled" }
}

/// What the store is doing locally for a module while the server settles.
enum ModuleOperation: Equatable, Sendable { case installing, updating, uninstalling }

enum ModuleVersion {
    /// Numeric dotted comparison ("1.10.0" > "1.9.2"); pre-release suffixes are ignored.
    static func isOlder(_ lhs: String, than rhs: String) -> Bool {
        func parts(_ v: String) -> [Int] {
            v.split(separator: "-").first.map { $0.split(separator: ".").map { Int($0) ?? 0 } } ?? []
        }
        let a = parts(lhs), b = parts(rhs)
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0, y = i < b.count ? b[i] : 0
            if x != y { return x < y }
        }
        return false
    }
}

/// What this build can actually run, stated as a runtime capability —
/// never as a list of bundled module ids (Andrei, 2026-12-12). A properly
/// published Forge module used to read "Not on iOS yet" simply because no
/// bundled manifest carried its id, while the install flow already held
/// the real verifier: the signed package plan is dispatched through
/// PackageMediaCompatibility, every required capability must be
/// host-supported, and bytes are digest-checked before activation
/// (ProductHubStore.validateSupportedPackagePlan). This gate therefore
/// answers only what the catalogue row itself proves:
/// - the product is for iOS, when it declares platforms at all;
/// - its kind has a package shape this host dispatches (module content,
///   panel content, theme, Gubic game + runtime), or code for it
///   genuinely ships in the app. Panel and theme joined only with their
///   complete verifiers, lifecycle and surfaces, never before.
/// Anything else stays fail-closed, and a module whose signed plan this
/// build cannot verify is refused at review with the real reason — the
/// button never guesses from an id.
enum ModuleHostRuntime {
    enum Restriction: LocalizedError, Equatable {
        case downloadedReactNative
        var errorDescription: String? {
            "This version uses React Native. This build of Modula can’t run downloaded React Native packages."
        }
    }

    /// The public listing can only restrict an offer. It cannot grant
    /// execution or prove that a downloaded package is first-party.
    static func restriction(for listing: ModuleListing?, moduleID: String, version: String?) -> Restriction? {
        guard let listing, listing.moduleId == moduleID,
              version == nil || listing.latestVersion == version,
              listing.usesReactNative, !RNContributionPolicy.allows(.thirdPartyDownloaded) else { return nil }
        return .downloadedReactNative
    }

    /// Kinds with a complete native package verifier in this build.
    static let packagedKinds: Set<String> = ["module", "game", "panel", "theme"]

    static func canRun(_ product: CatalogueProduct, hasBundledCode: Bool) -> Bool {
        let platforms = product.platforms.map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
        if !platforms.isEmpty, !platforms.contains("ios") { return false }
        if packagedKinds.contains(ProductHubKinds.normalize(product.productKind)) { return true }
        return hasBundledCode
    }
}

/// What the install review must say plainly for panel and theme plans,
/// beyond the permission list (#717 N7). A utility's private state is
/// real storage even though declaring the capability is its grant, and
/// a theme requests nothing and never applies itself.
enum PackageReviewNotices {
    static let utilityCapabilities: Set<String> = [
        "ui.utilityTimer@1", "ui.utilityCalculator@1", "ui.utilityConverter@1",
    ]

    static func notices(productKind: String?, requiredCapabilities: [String]) -> [String] {
        switch productKind {
        case "theme":
            return ["This theme requests nothing: no permissions, no data, no network. "
                + "Installing it changes nothing you see — you choose it in Appearance, "
                + "and an update waits until you choose it too."]
        case "panel" where !utilityCapabilities.isDisjoint(with: requiredCapabilities):
            return ["This panel keeps its own small private state on this iPhone "
                + "(for example a timer, calculator history or converter amount), "
                + "only for your account. It is deleted with the panel or the account. "
                + "Declaring the utility is the grant; it reaches no network or other module."]
        default:
            return []
        }
    }
}

struct ModuleDetailPresentation: Equatable {
    var product: CatalogueProduct
    var installation: ModuleInstallation?
    var operation: ModuleOperation?
    /// Native code for this module ships in the app (bundled runtime entry).
    var bundled: Bool
    var bundledVersion: String?
    var signedIn: Bool = true
    var latestRestriction: ModuleHostRuntime.Restriction? = nil

    var installed: Bool { installation?.isPresent == true }

    /// The store button. Install state comes from the server; whether this
    /// build can run the product is ModuleHostRuntime, not a bundled-id
    /// list. A bundled module still has to be installed for the account,
    /// because its records are scoped to the installation.
    var primaryAction: ModulePrimaryAction {
        switch operation {
        case .installing: return .installing
        case .updating: return .updating
        case .uninstalling: return .uninstalling
        case nil: break
        }
        let status = product.installability?.status.lowercased() ?? product.status.lowercased()
        if let installation, installation.isPresent {
            if installation.isTransitioning {
                switch installation.status {
                case "uninstalling": return .uninstalling
                case "updating": return .updating
                default: return .installing
                }
            }
            guard ModuleHostRuntime.canRun(product, hasBundledCode: bundled) else { return .unavailable }
            if latestRestriction != nil, installation.version == product.latestVersion { return .unavailable }
            if updateAvailable { return .update }
            return .open
        }
        if product.latestRevoked || product.latestQuarantined { return .notAvailable }
        if status.contains("incompatible") { return .incompatible }
        if status.contains("coming") || product.status.lowercased() == "planned" { return .comingSoon }
        if !product.downloadable { return .notAvailable }
        if latestRestriction != nil { return .unavailable }
        guard ModuleHostRuntime.canRun(product, hasBundledCode: bundled) else { return .unavailable }
        return signedIn ? .install : .signIn
    }

    /// An update is offered when the registry has a newer, downloadable
    /// release than the account's installation: a revoked, quarantined or
    /// unverified latest is never an Update button. Host compatibility is
    /// the registry's decision (`ModulaHost.version`), not a comparison
    /// with the bundled module code's version label.
    var updateAvailable: Bool {
        guard latestRestriction == nil, product.downloadable,
              let current = installation?.version, let latest = product.latestVersion else { return false }
        return ModuleVersion.isOlder(current, than: latest)
    }

    var canUninstall: Bool { installed && operation == nil && installation?.isTransitioning == false }

    var tags: [String] {
        var values: [String] = []
        if !product.productKind.isEmpty { values.append(product.productKind.capitalized) }
        values.append(contentsOf: product.platforms.map { $0.uppercased() == "IOS" ? "iOS" : $0.capitalized })
        if latestRestriction == nil, product.downloadable, ModuleHostRuntime.canRun(product, hasBundledCode: bundled) { values.append("Installable") }
        return values
    }
}

/// Lenient view of `GET /v1/registry/modules/:id`. Every field is optional so a catalogue
/// that omits (or later adds) marketplace data never breaks the detail page.
struct ModuleListing: Equatable, Sendable {
    struct Permission: Equatable, Sendable, Identifiable {
        var id: String { permission }
        let permission: String
        let risk: String
        let reason: String
    }
    struct Preview: Equatable, Sendable, Identifiable {
        let id: String
        let source: URL
        let alt: String?
        let aspect: Double?
    }
    /// One declared product dependency from the listing's top-level
    /// "dependencies" array: the module this one needs, the range it needs,
    /// whether it is optional, and the highest published version that
    /// satisfies the range (nil when none does).
    struct Dependency: Equatable, Sendable, Identifiable {
        var id: String { moduleId }
        let moduleId: String
        let versionRange: String
        let optional: Bool
        let resolvedVersion: String?
    }

    var moduleId: String
    var name: String?
    var description: String?
    var publisherName: String?
    var publisherWebsite: URL?
    var latestVersion: String?
    var usesReactNative: Bool
    var trust: String?
    var category: String?
    var ageRating: String?
    var privacy: String?
    var offlineSupport: Bool?
    var syncSupport: Bool?
    var inAppPurchases: Bool?
    var ratingAverage: Double?
    var ratingCount: Int = 0
    var installCount: Int?
    var chartRank: Int?
    var chartCategory: String?
    /// Category size behind the rank; without it a rank means nothing.
    var chartTotal: Int?
    var publishedAt: Date?
    var sizeBytes: Int?
    var releaseNotes: [String] = []
    var permissions: [Permission] = []
    var dependencies: [Dependency] = []
    var previews: [Preview] = []
    var platforms: [String] = []
    var minimumHostVersion: String?
    var iconURL: URL?
    var coverURL: URL?

    init?(json: JSONValue) {
        guard let id = json["moduleId"]?.string else { return nil }
        moduleId = id
        name = json["name"]?.string
        description = json["description"]?.string
        publisherName = json["publisher"]?["displayName"]?.string
        publisherWebsite = Self.https(json["publisher"]?["website"]?.string)
        latestVersion = json["latestVersion"]?.string
        usesReactNative = [json["manifest"], json["product"], json].contains { source in
            let frontend = source?["frontend"]
            return source?["frontendMode"]?.string == "react-native"
                || frontend?["mode"]?.string == "react-native"
                || frontend?["mediaType"]?.string == RNContributionPackage.mediaType
        }
        trust = json["trust"]?.string
        let market = json["marketplace"]
        func declared(_ key: String) -> JSONValue? {
            guard let entry = market?[key], entry["state"]?.string != "undeclared" else { return nil }
            return entry["value"]
        }
        category = declared("category")?.string
        ageRating = declared("ageRating")?.string
        privacy = declared("privacy")?.string
        offlineSupport = declared("offlineSupport")?.bool
        syncSupport = declared("syncSupport")?.bool
        inAppPurchases = declared("inAppPurchases")?.bool
        ratingAverage = market?["rating"]?["average"]?.number
        ratingCount = market?["rating"]?["count"]?.int ?? 0
        installCount = market?["installations"]?["count"]?.int
        chartRank = market?["chart"]?["rank"]?.int
        chartCategory = market?["chart"]?["category"]?.string
        chartTotal = market?["chart"]?["totalModules"]?.int
        let release = market?["release"]
        publishedAt = Self.date(release?["publishedAt"]?.string ?? json["publishedAt"]?.string)
        sizeBytes = release?["sizeBytes"]?.int ?? json["releaseSizeBytes"]?.int
        let notes = (release?["notes"]?.array ?? json["releaseNotes"]?.array ?? []).compactMap(\.string)
        releaseNotes = Array(notes.prefix(20))
        permissions = (json["permissions"]?.array ?? []).prefix(50).compactMap { item in
            guard let name = item["permission"]?.string else { return nil }
            return Permission(permission: name, risk: item["risk"]?.string ?? "unknown", reason: item["reason"]?.string ?? "")
        }
        dependencies = (json["dependencies"]?.array ?? []).prefix(50).compactMap { item in
            guard let dependencyID = item["moduleId"]?.string else { return nil }
            return Dependency(moduleId: dependencyID,
                              versionRange: item["versionRange"]?.string ?? "",
                              optional: item["optional"]?.bool ?? false,
                              resolvedVersion: item["resolvedVersion"]?.string)
        }
        let presentation = CataloguePresentation.from(json["presentation"])
        let registryShots = (presentation?.screenshots ?? []).prefix(10).enumerated().compactMap { index, shot -> Preview? in
            guard let url = shot.source else { return nil }
            let w = shot.width ?? 0, h = shot.height ?? 0
            return Preview(id: shot.sha256 ?? "screenshot-\(index)", source: url, alt: shot.alt, aspect: w > 0 && h > 0 ? w / h : nil)
        }
        let marketPreviews = (market?["previews"]?.array ?? []).prefix(10).enumerated().compactMap { index, item -> Preview? in
            guard item["type"]?.string ?? "image" == "image", let url = Self.https(item["source"]?.string) else { return nil }
            let w = item["width"]?.number, h = item["height"]?.number
            return Preview(id: item["id"]?.string ?? "preview-\(index)", source: url, alt: item["alt"]?.string,
                           aspect: (w ?? 0) > 0 && (h ?? 0) > 0 ? w! / h! : nil)
        }
        // Registry presentation (latest published version) wins over legacy marketplace fields.
        previews = registryShots.isEmpty ? Array(marketPreviews) : Array(registryShots)
        platforms = (json["compatibility"]?["platforms"]?.array ?? []).compactMap(\.string)
        minimumHostVersion = json["compatibility"]?["minimumModulaHostVersion"]?.string
        iconURL = presentation?.icon?.source ?? Self.https(market?["icon"]?.string ?? market?["icon"]?["source"]?.string)
        coverURL = presentation?.cover?.source ?? Self.https(market?["cover"]?.string ?? market?["cover"]?["source"]?.string)
    }

    /// Only absolute https URLs are loaded remotely.
    static func https(_ value: String?) -> URL? {
        guard let value, let url = URL(string: value), url.scheme == "https", url.host != nil else { return nil }
        return url
    }

    static func date(_ value: String?) -> Date? {
        guard let value else { return nil }
        return ModulaISODate.parse(value)  // shared cached formatters (was two allocations per field)
    }

    var highRiskCount: Int { permissions.filter { ["high", "restricted"].contains($0.risk) }.count }
}

/// Account-relative dependency resolution for one module, from
/// "GET /v1/modules/:moduleId/dependency-resolution". Decoding is tolerant:
/// every field beyond the module id may be missing on older servers, and a
/// malformed sub-tree degrades to an empty value instead of failing the page.
struct ModuleDependencyResolution: Codable, Sendable, Equatable {
    struct Dependency: Codable, Sendable, Equatable, Identifiable {
        var id: String { moduleId }
        let moduleId: String
        let versionRange: String?
        let kind: String?
        let resolvedVersion: String?
        let state: String?
        let blocking: Bool?

        var isOptional: Bool { kind == "optional" }

        /// User-facing state copy for the caller-relative states the server
        /// reports; nil for a missing or unknown state so the view can fall
        /// back to the declared listing data.
        var stateText: String? {
            switch state {
            case "satisfied": "Installed"
            case "notInstalled": "Needs install"
            case "installedDisabled": "Installed - disabled"
            case "versionMismatch": "Version mismatch"
            case "unavailable": "Unavailable"
            default: nil
            }
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            moduleId = try container.decode(String.self, forKey: .moduleId)
            versionRange = try container.decodeIfPresent(String.self, forKey: .versionRange)
            kind = try container.decodeIfPresent(String.self, forKey: .kind)
            resolvedVersion = try container.decodeIfPresent(String.self, forKey: .resolvedVersion)
            state = try container.decodeIfPresent(String.self, forKey: .state)
            blocking = try container.decodeIfPresent(Bool.self, forKey: .blocking)
        }

        private enum CodingKeys: String, CodingKey {
            case moduleId, versionRange, kind, resolvedVersion, state, blocking
        }
    }

    struct InstallEntry: Codable, Sendable, Equatable, Identifiable {
        var id: String { moduleId }
        let moduleId: String
        let version: String?

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            moduleId = try container.decode(String.self, forKey: .moduleId)
            version = try container.decodeIfPresent(String.self, forKey: .version)
        }

        private enum CodingKeys: String, CodingKey { case moduleId, version }
    }

    struct TreeNode: Codable, Sendable, Equatable {
        let moduleId: String
        let version: String?
        let children: [TreeNode]?

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            moduleId = try container.decode(String.self, forKey: .moduleId)
            version = try container.decodeIfPresent(String.self, forKey: .version)
            children = try container.decodeIfPresent([TreeNode].self, forKey: .children)
        }

        private enum CodingKeys: String, CodingKey { case moduleId, version, children }
    }

    let moduleId: String
    let version: String?
    let installable: Bool?
    let dependencies: [Dependency]
    let tree: TreeNode?
    let installOrder: [InstallEntry]
    let errors: [String]

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        moduleId = try container.decode(String.self, forKey: .moduleId)
        version = try container.decodeIfPresent(String.self, forKey: .version)
        installable = try container.decodeIfPresent(Bool.self, forKey: .installable)
        dependencies = (try? container.decode([Dependency].self, forKey: .dependencies)) ?? []
        tree = try? container.decode(TreeNode.self, forKey: .tree)
        installOrder = (try? container.decode([InstallEntry].self, forKey: .installOrder)) ?? []
        errors = (try? container.decode([String].self, forKey: .errors)) ?? []
    }

    private enum CodingKeys: String, CodingKey {
        case moduleId, version, installable, dependencies, tree, installOrder, errors
    }
}

/// Where a piece of store artwork comes from. Artwork is only ever loaded from the
/// verified registry listing (https URLs); the app bundles no module art. When there is
/// no source the view draws a neutral placeholder.
enum ModuleArtSource: Equatable, Sendable {
    case remote(URL)

    init?(_ raw: String?) {
        guard let raw, !raw.isEmpty, let url = ModuleListing.https(raw) else { return nil }
        self = .remote(url)
    }
}

struct ModuleScreenshot: Equatable, Identifiable, Sendable {
    let id: String
    let source: ModuleArtSource
    let alt: String
    let aspect: Double
}

/// Store artwork resolved from the registry listing; anything missing is drawn as a
/// neutral placeholder by the views.
struct ModuleArtwork: Equatable, Sendable {
    var icon: ModuleArtSource?
    var cover: ModuleArtSource?
    var screenshots: [ModuleScreenshot]

    /// The detail listing wins; the catalogue list item's registry presentation (same
    /// latest published version) fills anything the listing has not loaded yet.
    init(listing: ModuleListing?, product: CatalogueProduct? = nil) {
        let presentation = product?.presentation
        icon = (listing?.iconURL ?? presentation?.icon?.source).map(ModuleArtSource.remote)
        cover = (listing?.coverURL ?? presentation?.cover?.source).map(ModuleArtSource.remote)
        let listed = (listing?.previews ?? []).map {
            ModuleScreenshot(id: $0.id, source: .remote($0.source), alt: $0.alt ?? "Screenshot", aspect: $0.aspect ?? 0.56)
        }
        let fallback = (presentation?.screenshots ?? []).enumerated().compactMap { index, shot -> ModuleScreenshot? in
            guard let url = shot.source else { return nil }
            let w = shot.width ?? 0, h = shot.height ?? 0
            return ModuleScreenshot(id: shot.sha256 ?? "screenshot-\(index)", source: .remote(url), alt: shot.alt ?? "Screenshot",
                                    aspect: w > 0 && h > 0 ? w / h : 0.56)
        }
        screenshots = listed.isEmpty ? fallback : listed
    }
}

struct ModulePermissionRecord: Identifiable, Hashable, Sendable {
    var id: String { capability }
    var capability: String
    var purpose: String
    var state: String
}

enum ModuleHostPermissions {
    static func records(from manifest: ModuleManifest?) -> [ModulePermissionRecord] {
        guard let manifest else { return [] }
        return manifest.permissions.map { permission in
            ModulePermissionRecord(
                capability: permission,
                purpose: purpose(for: permission),
                state: "Declared by the product, enforced by Modula"
            )
        }
    }

    static func purpose(for permission: String) -> String {
        switch permission {
        case "backend.records.list", "backend.records.get":
            return "Read records this module stores on your account"
        case "backend.records.create":
            return "Create records this module stores on your account"
        case "backend.records.update":
            return "Change records this module stores on your account"
        case "backend.records.delete":
            return "Delete records this module stores on your account"
        case "storage:records":
            // ModulePolicy.registryAllows: this one registry grant covers
            // every backend.records action. Never read-only wording.
            return "Read, create, change and delete records this module stores on your account"
        case "settings:register":
            return "Register settings screens. This does not allow reading or writing settings values."
        case "settings:read":
            return "Read this module’s settings"
        case "settings:write":
            return "Change this module’s settings"
        case "notifications":
            return "Notify you about module activity"
        case "mediaPicker":
            return "Open the system photo or file picker"
        case "share":
            return "Open the system share sheet"
        case "biometrics":
            return "Use Face ID or Touch ID for this module"
        case "secureStorage":
            return "Store secrets for this module in the Keychain"
        case "localIntelligence":
            return "Use on-device Nodus. Content marked localOnly never leaves this iPhone."
        case "backgroundTask":
            return "Run a short background task for this module"
        default:
            // Registry vocabulary (records/finance/media/sharing) and the
            // remaining host actions share the consent map below, so
            // Technical details can never say less than the install sheet.
            // Unknown identifiers fail honest, never raw as the main text.
            return ProductHubPermissionLanguage.singleLine(permission)
                ?? "A capability Modula can't describe yet."
        }
    }
}

// MARK: - Permissions in human language

/// People grant; manifests request. Capabilities are grouped by meaning —
/// "Data in your account", "Your Finance", "Notifications" — with the raw
/// identifiers kept behind a Technical details disclosure. An identifier
/// this map does not know fails honest ("a capability Modula can't describe
/// yet"), never silently hidden and never shown raw as the main text.
enum ProductHubPermissionLanguage {
    struct Group: Identifiable, Equatable {
        let id: String
        let title: String
        let symbol: String
        let line: String
        let permissions: [ModuleListing.Permission]
        var hasHighRisk: Bool { permissions.contains { ["high", "restricted"].contains($0.risk.lowercased()) } }
    }

    /// Verified grant state for the detail page, fail-closed. "Granted" is
    /// said only when a verified grant list covers the declared set;
    /// loading, failed-with-nothing-verified, failed-with-last-verified
    /// and partial are distinct states, and none of them guesses.
    enum GrantSummary: Equatable {
        case notInstalled
        case checking
        /// Fetch failed and nothing was ever verified.
        case unverified
        case allGranted(lastVerifiedOnly: Bool)
        case partial(missing: Int, total: Int, lastVerifiedOnly: Bool)
    }

    static func grantSummary(installed: Bool, declared: [String], verifiedGrants: [String]?, failed: Bool) -> GrantSummary {
        guard installed else { return .notInstalled }
        guard let verifiedGrants else { return failed ? .unverified : .checking }
        let missing = declared.filter { !verifiedGrants.contains($0) }.count
        return missing == 0
            ? .allGranted(lastVerifiedOnly: failed)
            : .partial(missing: missing, total: declared.count, lastVerifiedOnly: failed)
    }

    private struct Known {
        let group: String
        let title: String
        let symbol: String
        /// Exactly this capability, no more. Records capabilities share a
        /// verb-aggregated line instead (see `recordsLine`).
        let line: String
    }

    /// The exact capabilities this build can describe. Detail and the
    /// install sheet render listing.permissions, which is REGISTRY
    /// vocabulary first (review 6307658573 A): storage:records, the three
    /// FinanceBridge.registryPermission grants, and the records/media/
    /// sharing patterns ModulePolicy actually honours (knownEntry). Host
    /// bridge actions stay, because a manifest can declare them. Anything
    /// else is honest unknown. This is consent UI: no line is inferred
    /// from a loose prefix, a registry pattern must match ModulePolicy's
    /// shape exactly, and finance.invoices.delete alone says only that it
    /// can delete invoices.
    private static let known: [String: Known] = [
        "backend.records.list": records, "backend.records.get": records,
        "backend.records.create": records, "backend.records.update": records,
        "backend.records.delete": records, "storage:records": records,

        // The three registry Finance grants, each naming every action
        // FinanceBridge.registryPermission maps onto it — no less.
        "finance:earnings:read": finance("See your Finance overview and creator earnings."),
        "finance:bookkeeping:read": finance("Read your Finance activity, settings, entries and invoices."),
        "finance:bookkeeping:write": finance("Change your Finance settings; create, change and delete Finance entries and invoices; mark invoices sent or void; record or void invoice payments; and create or revoke invoice share links."),

        "finance.overview": finance("See your Finance overview."),
        "finance.activity.list": finance("See your Finance activity."),
        "finance.creator.get": finance("See your creator Finance summary."),
        "finance.creator.entries": finance("See your creator Finance entries."),
        "finance.settings.get": finance("Read your Finance settings."),
        "finance.settings.update": finance("Change your Finance settings."),
        "finance.entries.get": finance("Read a Finance entry."),
        "finance.entries.create": finance("Create Finance entries."),
        "finance.entries.update": finance("Change Finance entries."),
        "finance.entries.delete": finance("Delete Finance entries."),
        "finance.invoices.list": finance("List your invoices."),
        "finance.invoices.get": finance("Read an invoice."),
        "finance.invoices.create": finance("Create invoices."),
        "finance.invoices.update": finance("Change invoices."),
        "finance.invoices.delete": finance("Delete invoices."),
        "finance.invoices.markSent": finance("Mark invoices as sent."),
        "finance.invoices.void": finance("Void invoices."),
        "finance.invoices.recordPayment": finance("Record payments on invoices."),
        "finance.invoices.voidPayment": finance("Void payments recorded on invoices."),
        "finance.invoices.share": finance("Create share links for invoices."),
        "finance.invoices.shareRevoke": finance("Revoke invoice share links."),
        "finance.preferences.get": finance("Read Finance preferences on this iPhone."),
        "finance.preferences.update": finance("Change Finance preferences on this iPhone."),
        "finance.biometric.confirm": Known(group: "security", title: "Security on this iPhone", symbol: "faceid",
                                           line: "Ask you to confirm with Face ID or Touch ID."),

        "settings:register": Known(group: "settings", title: "Its settings", symbol: "gearshape",
                                   line: "Register its own settings screens. This does not allow reading or writing settings values."),
        "settings:read": Known(group: "settings", title: "Its settings", symbol: "gearshape",
                               line: "Read its own settings."),
        "settings:write": Known(group: "settings", title: "Its settings", symbol: "gearshape",
                                line: "Change its own settings."),
        "notifications": Known(group: "notifications", title: "Notifications", symbol: "bell",
                               line: "Notify you about its activity."),
        "mediaPicker": Known(group: "files", title: "Files and photos", symbol: "photo.on.rectangle",
                             line: "Open the system photo or file picker."),
        "share": Known(group: "sharing", title: "Sharing", symbol: "square.and.arrow.up",
                       line: "Open the system share sheet."),
        "biometrics": Known(group: "security", title: "Security on this iPhone", symbol: "faceid",
                            line: "Use Face ID or Touch ID."),
        "secureStorage": Known(group: "security", title: "Security on this iPhone", symbol: "faceid",
                               line: "Store secrets for it in the Keychain."),
        "localIntelligence": Known(group: "intelligence", title: "On-device intelligence", symbol: "brain",
                                   line: "Use on-device Nodus. Content marked local-only never leaves this iPhone."),
        "backgroundTask": Known(group: "background", title: "In the background", symbol: "moon",
                                line: "Run a short background task."),

        "navigation.open": inside("Open screens inside Modula."),
        "haptics.selection": inside("Use a gentle selection haptic."),
        "haptics.confirmation": inside("Use a confirmation haptic."),
        "diagnostics.ready": inside("Tell Modula it loaded."),
        "diagnostics.dataReady": inside("Tell Modula its data is ready."),
        "diagnostics.fail": inside("Tell Modula something failed."),
    ]

    private static let records = Known(group: "records", title: "Data in your account", symbol: "tray.full", line: "")
    private static func finance(_ line: String) -> Known {
        Known(group: "finance", title: "Your Finance", symbol: "banknote", line: line)
    }
    private static func inside(_ line: String) -> Known {
        Known(group: "inside", title: "Inside Modula", symbol: "square.grid.2x2", line: line)
    }

    /// Exact entry for one identifier: the table above, or a registry
    /// pattern in precisely the shape ModulePolicy.classify accepts
    /// (family:subject:action, nothing empty) with an action the host
    /// honours. Media and sharing say only what the host proves
    /// (ModulePolicy.hostCapabilities: the picker, the share sheet) —
    /// a read/write suffix never becomes a library claim.
    private static func knownEntry(_ id: String) -> Known? {
        if let entry = known[id] { return entry }
        let parts = id.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        guard parts.count >= 3, parts.allSatisfy({ !$0.isEmpty }),
              let action = parts.last else { return nil }
        switch parts[0] {
        case "records" where ["read", "write", "delete"].contains(action):
            return records
        case "media" where ["read", "write"].contains(action):
            return Known(group: "files", title: "Files and photos", symbol: "photo.on.rectangle",
                         line: "Open the system photo or file picker.")
        case "sharing" where ["read", "write"].contains(action):
            return Known(group: "sharing", title: "Sharing", symbol: "square.and.arrow.up",
                         line: "Open the system share sheet.")
        default:
            return nil
        }
    }

    /// One identifier's exact line, for Technical details. Nil is unknown.
    static func singleLine(_ id: String) -> String? {
        guard let entry = knownEntry(id) else { return nil }
        return entry.group == "records"
            ? recordsLine([ModuleListing.Permission(permission: id, risk: "", reason: "")])
            : entry.line
    }

    static func groups(_ permissions: [ModuleListing.Permission]) -> [Group] {
        var order: [String] = []
        var buckets: [String: (title: String, symbol: String, items: [ModuleListing.Permission])] = [:]
        for permission in permissions {
            let entry = knownEntry(permission.permission)
            let id = entry?.group ?? "other"
            if buckets[id] == nil {
                order.append(id)
                buckets[id] = (entry?.title ?? "Other capabilities",
                               entry?.symbol ?? "questionmark.circle", [])
            }
            buckets[id]?.items.append(permission)
        }
        return order.compactMap { id in
            guard let bucket = buckets[id] else { return nil }
            let line: String
            switch id {
            case "records": line = recordsLine(bucket.items)
            case "other":
                line = bucket.items.count == 1
                    ? "A capability Modula can't describe yet. The exact identifier is in Technical details."
                    : "Capabilities Modula can't describe yet. The exact identifiers are in Technical details."
            default:
                // Each declared capability's own exact line, once.
                var seen = Set<String>()
                line = bucket.items.compactMap { knownEntry($0.permission)?.line }
                    .filter { seen.insert($0).inserted }
                    .joined(separator: " ")
            }
            return Group(id: id, title: bucket.title, symbol: bucket.symbol,
                         line: line, permissions: bucket.items)
        }
    }

    /// Verbs from the exact records capabilities declared: a read-only
    /// product never claims it can delete, and storage:records — which
    /// ModulePolicy.registryAllows treats as covering every
    /// backend.records action — never reads as read-only. A registry
    /// records grant takes its verb from the suffix the host honours:
    /// read is list/get, write is create/update, delete is delete.
    private static func recordsLine(_ items: [ModuleListing.Permission]) -> String {
        var canRead = false, canCreate = false, canChange = false, canDelete = false
        for id in Set(items.map(\.permission)) {
            switch id {
            case "backend.records.list", "backend.records.get": canRead = true
            case "backend.records.create": canCreate = true
            case "backend.records.update": canChange = true
            case "backend.records.delete": canDelete = true
            case "storage:records":
                canRead = true; canCreate = true; canChange = true; canDelete = true
            default:
                guard knownEntry(id)?.group == "records" else { continue }
                switch id.split(separator: ":").last {
                case "read": canRead = true
                case "write": canCreate = true; canChange = true
                case "delete": canDelete = true
                default: break
                }
            }
        }
        var verbs: [String] = []
        if canRead { verbs.append("read") }
        if canCreate { verbs.append("create") }
        if canChange { verbs.append("change") }
        if canDelete { verbs.append("delete") }
        guard !verbs.isEmpty else { return "A capability Modula can't describe yet." }
        let joined = verbs.count == 1 ? verbs[0]
            : verbs.dropLast().joined(separator: ", ") + " and " + verbs[verbs.count - 1]
        return "\(joined.prefix(1).uppercased())\(joined.dropFirst()) the data it stores in your account."
    }
}

// MARK: - Reviews (real, read-only)

/// One review from `GET /v1/registry/modules/:id/reviews`: a person's own
/// rating and words, for the version they reviewed. The server returns
/// only the public handle, excludes hidden reviews, and (#442) counts one
/// rating per account in the listing aggregate — so this section never
/// restates an aggregate of its own, which on an older server could
/// disagree with the listing. Individual reviews are shown as what they
/// are, however few; the honesty threshold governs averages, not people.
struct ProductReview: Equatable, Sendable, Identifiable {
    let id: String
    let version: String
    let rating: Int
    let text: String?
    let authorHandle: String?
    let isOwn: Bool
    let createdAt: Date?

    init?(json: JSONValue) {
        guard let id = json["reviewId"]?.string, !id.isEmpty,
              let rating = json["rating"]?.int, (1...5).contains(rating) else { return nil }
        self.id = id
        version = json["version"]?.string ?? ""
        self.rating = rating
        let raw = json["reviewText"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines)
        text = (raw?.isEmpty ?? true) ? nil : raw.map { String($0.prefix(2000)) }
        let handle = json["authorHandle"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines)
        authorHandle = (handle?.isEmpty ?? true) ? nil : handle
        isOwn = json["isOwnReview"]?.bool ?? false
        createdAt = ModuleListing.date(json["createdAt"]?.string)
    }

    /// Who wrote it, in words. A missing handle is not dressed up as a
    /// name, and your own review says so.
    var authorLine: String {
        if isOwn { return "Your review" }
        guard let authorHandle else { return "A Modula member" }
        return authorHandle.hasPrefix("@") ? authorHandle : "@\(authorHandle)"
    }
}

struct ProductReviewPage: Equatable, Sendable {
    let reviews: [ProductReview]
    let nextCursor: String?

    init(json: JSONValue) {
        reviews = (json["reviews"]?.array ?? []).prefix(100).compactMap(ProductReview.init(json:))
        let cursor = json["nextCursor"]?.string
        nextCursor = (cursor?.isEmpty ?? true) ? nil : cursor
    }

    /// A later page appended without ever showing one review twice.
    static func merging(_ existing: [ProductReview], _ page: [ProductReview]) -> [ProductReview] {
        var seen = Set(existing.map(\.id))
        return existing + page.filter { seen.insert($0.id).inserted }
    }
}

extension GreenfieldClient {
    /// Reviews need an account on the server (any account may read them);
    /// the caller only asks when signed in.
    func productReviews(_ moduleID: String, cursor: String? = nil) async throws -> ProductReviewPage {
        guard let path = Self.modulePath(moduleID) else { throw APIError.invalidResponse }
        var route = "/v1/registry/modules/\(path)/reviews?limit=10"
        if let cursor {
            let safe = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
            guard let encoded = cursor.addingPercentEncoding(withAllowedCharacters: safe) else {
                throw APIError.invalidResponse
            }
            route += "&cursor=\(encoded)"
        }
        return ProductReviewPage(json: try await authenticatedJSON("GET", path: route))
    }
}
