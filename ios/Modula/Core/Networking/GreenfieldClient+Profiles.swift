import Foundation

/// Profile Packages (DESIGN.md §5/§7/§10): assembly profiles — named,
/// portable arrangements of the shell owned by an account — and custom
/// profile tabs. Models are hand-written against the merged server contract
/// (modula-latest main 5ba619e6, migrations 163/164), following the
/// `GreenfieldClient+Intelligence.swift` conventions: every call goes
/// through `authenticatedJSON` and decodes from `JSONValue`.
///
/// Contract notes that shaped this file:
/// - Every response is the standard envelope; `authenticatedJSON` already
///   unwraps `data`.
/// - The export endpoint is the exception: the package document must be
///   saved as the server's exact bytes, so `exportProfilePackageData`
///   uses `authenticatedExportData`, which slices the `data` member's raw
///   byte range out of the envelope — the document is never re-serialised.
/// - The merged package validator (package.ts) accepts ONLY
///   `tabs/boardWidgetIds/installed/featuredModuleIds` inside `assembly`;
///   it rejects an `assembly.profileTabs` key. The §10.3 tab section is
///   therefore carried client-side as a decoded-if-present field and is
///   applied through the profile-tabs endpoints (see
///   `ProfileAssemblyApplier`), never PATCHed into the assembly section.

// MARK: - Package document DTOs (modula.profile v1, DESIGN §2)

struct ProfilePackageIdentity: Equatable, Sendable {
    var displayName: String?
    var bio: String?
    var avatarUri: String?
    var coverUri: String?
    var coverColour: String?

    static func from(_ value: JSONValue?) -> ProfilePackageIdentity {
        ProfilePackageIdentity(
            displayName: value?["displayName"]?.string,
            bio: value?["bio"]?.string,
            avatarUri: value?["avatarUri"]?.string,
            coverUri: value?["coverUri"]?.string,
            coverColour: value?["coverColour"]?.string
        )
    }

    var jsonValue: JSONValue {
        var object: [String: JSONValue] = [:]
        if let displayName { object["displayName"] = .string(displayName) }
        if let bio { object["bio"] = .string(bio) }
        if let avatarUri { object["avatarUri"] = .string(avatarUri) }
        if let coverUri { object["coverUri"] = .string(coverUri) }
        if let coverColour { object["coverColour"] = .string(coverColour) }
        return .object(object)
    }
}

struct ProfileAssemblyTabRef: Equatable, Sendable {
    var id: String
    var kind: String
    var artefactId: String?

    static func from(_ value: JSONValue) -> ProfileAssemblyTabRef? {
        guard let id = value["id"]?.string, let kind = value["kind"]?.string else { return nil }
        return ProfileAssemblyTabRef(id: id, kind: kind, artefactId: value["artefactId"]?.string)
    }

    var jsonValue: JSONValue {
        var object: [String: JSONValue] = ["id": .string(id), "kind": .string(kind)]
        if let artefactId { object["artefactId"] = .string(artefactId) }
        return .object(object)
    }
}

struct ProfileInstalledRef: Equatable, Sendable, Identifiable {
    var artefactId: String
    var kind: String
    var version: String?
    var id: String { artefactId }

    static func from(_ value: JSONValue) -> ProfileInstalledRef? {
        guard let artefactId = value["artefactId"]?.string, let kind = value["kind"]?.string else { return nil }
        return ProfileInstalledRef(artefactId: artefactId, kind: kind, version: value["version"]?.string)
    }

    var jsonValue: JSONValue {
        .object([
            "artefactId": .string(artefactId),
            "kind": .string(kind),
            "version": version.map(JSONValue.string) ?? .null,
        ])
    }
}

/// One entry of the §10.3 `assembly.profileTabs` package section. Decoded
/// when a server document carries it; the merged server validator does not
/// accept it back inside `assembly`, so it is never serialised into a
/// profile PATCH — apply goes through the profile-tabs endpoints instead.
struct ProfileTabSectionEntry: Equatable, Sendable, Identifiable {
    var kind: String
    var builtinKey: String?
    var title: String
    var icon: String?
    var hidden: Bool
    var target: ProfileTabTarget
    var id: String { "\(kind):\(builtinKey ?? target.stableKey):\(title)" }

    static func from(_ value: JSONValue) -> ProfileTabSectionEntry? {
        guard let kind = value["kind"]?.string, let title = value["title"]?.string else { return nil }
        return ProfileTabSectionEntry(
            kind: kind,
            builtinKey: value["builtinKey"]?.string,
            title: title,
            icon: value["icon"]?.string,
            hidden: value["hidden"]?.bool ?? false,
            target: ProfileTabTarget.from(value["target"])
        )
    }
}

struct ProfilePackageAssembly: Equatable, Sendable {
    var tabs: [ProfileAssemblyTabRef] = []
    var boardWidgetIds: [String] = []
    var installed: [ProfileInstalledRef] = []
    var featuredModuleIds: [String] = []
    /// §10.3 section, present only when the source document carried it.
    var profileTabs: [ProfileTabSectionEntry]?

    static func from(_ value: JSONValue?) -> ProfilePackageAssembly {
        guard let value else { return ProfilePackageAssembly() }
        return ProfilePackageAssembly(
            tabs: (value["tabs"]?.array ?? []).compactMap(ProfileAssemblyTabRef.from),
            boardWidgetIds: (value["boardWidgetIds"]?.array ?? []).compactMap(\.string),
            installed: (value["installed"]?.array ?? []).compactMap(ProfileInstalledRef.from),
            featuredModuleIds: (value["featuredModuleIds"]?.array ?? []).compactMap(\.string),
            profileTabs: value["profileTabs"]?.array.map { $0.compactMap(ProfileTabSectionEntry.from) }
        )
    }

    /// Serialises ONLY the keys the merged server validator allows inside
    /// `assembly` (see the file header). `profileTabs` is deliberately
    /// excluded — sending it would fail the whole PATCH.
    var jsonValue: JSONValue {
        .object([
            "tabs": .array(tabs.map(\.jsonValue)),
            "boardWidgetIds": .array(boardWidgetIds.map(JSONValue.string)),
            "installed": .array(installed.map(\.jsonValue)),
            "featuredModuleIds": .array(featuredModuleIds.map(JSONValue.string)),
        ])
    }
}

struct ProfilePackageAppearance: Equatable, Sendable {
    var mode: String
    var variant: String
    var surface: String
    var accentId: String
    var customAccent: String?
    var textScale: Double
    var boldText: Bool
    var reduceMotion: Bool
    var reduceTransparency: Bool
    var increaseContrast: Bool

    static func from(_ value: JSONValue) -> ProfilePackageAppearance? {
        guard let mode = value["mode"]?.string, let variant = value["variant"]?.string,
              let surface = value["surface"]?.string, let accentId = value["accentId"]?.string,
              let textScale = value["textScale"]?.number else { return nil }
        return ProfilePackageAppearance(
            mode: mode, variant: variant, surface: surface, accentId: accentId,
            customAccent: value["customAccent"]?.string,
            textScale: textScale,
            boldText: value["boldText"]?.bool ?? false,
            reduceMotion: value["reduceMotion"]?.bool ?? false,
            reduceTransparency: value["reduceTransparency"]?.bool ?? false,
            increaseContrast: value["increaseContrast"]?.bool ?? false
        )
    }

    var jsonValue: JSONValue {
        .object([
            "mode": .string(mode), "variant": .string(variant), "surface": .string(surface),
            "accentId": .string(accentId),
            "customAccent": customAccent.map(JSONValue.string) ?? .null,
            "textScale": .number(textScale),
            "boldText": .bool(boldText), "reduceMotion": .bool(reduceMotion),
            "reduceTransparency": .bool(reduceTransparency), "increaseContrast": .bool(increaseContrast),
        ])
    }
}

struct ProfilePackageSettings: Equatable, Sendable {
    var appearance: ProfilePackageAppearance?
    /// App-preference values are only ever Bool or String on the wire
    /// (server `validateAppPreferencePatch`).
    var preferences: [String: JSONValue]?

    static func from(_ value: JSONValue?) -> ProfilePackageSettings {
        guard let value else { return ProfilePackageSettings() }
        var preferences: [String: JSONValue]?
        if case .object(let raw) = value["preferences"] { preferences = raw }
        return ProfilePackageSettings(
            appearance: value["appearance"].flatMap(ProfilePackageAppearance.from),
            preferences: preferences
        )
    }

    var jsonValue: JSONValue {
        var object: [String: JSONValue] = [:]
        if let appearance { object["appearance"] = appearance.jsonValue }
        if let preferences { object["preferences"] = .object(preferences) }
        return .object(object)
    }
}

// MARK: - Assembly profile DTOs (DESIGN §5)

struct ProfileAssemblySummary: Equatable, Sendable, Identifiable {
    var id: String
    var name: String
    var visibility: String
    var origin: String
    var sourceHandle: String?
    var sourceName: String?
    var version: Int
    var createdAt: String?
    var updatedAt: String?

    static func from(_ value: JSONValue) -> ProfileAssemblySummary? {
        guard let id = value["id"]?.string, let name = value["name"]?.string else { return nil }
        return ProfileAssemblySummary(
            id: id, name: name,
            visibility: value["visibility"]?.string ?? "private",
            origin: value["origin"]?.string ?? "created",
            sourceHandle: value["source"]?["handle"]?.string,
            sourceName: value["source"]?["name"]?.string,
            version: value["version"]?.int ?? 1,
            createdAt: value["createdAt"]?.string,
            updatedAt: value["updatedAt"]?.string
        )
    }
}

struct ProfileAssemblyDetail: Equatable, Sendable, Identifiable {
    var summary: ProfileAssemblySummary
    var identity: ProfilePackageIdentity
    var assembly: ProfilePackageAssembly
    var settings: ProfilePackageSettings
    var id: String { summary.id }

    static func from(_ value: JSONValue) -> ProfileAssemblyDetail? {
        let payload = value["profile"] ?? value
        guard let summary = ProfileAssemblySummary.from(payload) else { return nil }
        return ProfileAssemblyDetail(
            summary: summary,
            identity: ProfilePackageIdentity.from(payload["identity"]),
            assembly: ProfilePackageAssembly.from(payload["assembly"]),
            settings: ProfilePackageSettings.from(payload["settings"])
        )
    }
}

struct PublicAssemblySummary: Equatable, Sendable, Identifiable {
    var id: String
    var name: String
    var updatedAt: String?

    static func from(_ value: JSONValue) -> PublicAssemblySummary? {
        guard let id = value["id"]?.string, let name = value["name"]?.string else { return nil }
        return PublicAssemblySummary(id: id, name: name, updatedAt: value["updatedAt"]?.string)
    }
}

// MARK: - Profile tab DTOs (DESIGN §10, api-contracts ProfileTabDto)

struct ProfileTabTarget: Equatable, Hashable, Sendable {
    var collectionId: String?
    var collectionName: String?
    var feedId: String?
    var feedTitle: String?
    var moduleId: String?
    var url: String?
    var unresolved: Bool = false

    var stableKey: String {
        collectionId ?? feedId ?? moduleId ?? url ?? collectionName ?? feedTitle ?? ""
    }

    var isUnresolved: Bool { unresolved }

    static func from(_ value: JSONValue?) -> ProfileTabTarget {
        ProfileTabTarget(
            collectionId: value?["collectionId"]?.string,
            collectionName: value?["collectionName"]?.string,
            feedId: value?["feedId"]?.string,
            feedTitle: value?["feedTitle"]?.string,
            moduleId: value?["moduleId"]?.string,
            url: value?["url"]?.string,
            unresolved: value?["unresolved"]?.bool ?? false
        )
    }

    /// The target as sent to the profile-tabs endpoints. `unresolved` is a
    /// package-section marker, never a live-store field, so it is omitted.
    var jsonValue: JSONValue {
        var object: [String: JSONValue] = [:]
        if let collectionId { object["collectionId"] = .string(collectionId) }
        if let collectionName { object["collectionName"] = .string(collectionName) }
        if let feedId { object["feedId"] = .string(feedId) }
        if let feedTitle { object["feedTitle"] = .string(feedTitle) }
        if let moduleId { object["moduleId"] = .string(moduleId) }
        if let url { object["url"] = .string(url) }
        return .object(object)
    }
}

struct ProfileTabDto: Equatable, Hashable, Sendable, Identifiable {
    var id: String
    /// builtin | collection | module | feed | link
    var kind: String
    /// posts | media | video | modules | saved when kind == builtin
    var builtinKey: String?
    var title: String
    var icon: String?
    var target: ProfileTabTarget
    var position: Int
    var hidden: Bool
    var version: Int
    var createdAt: String?
    var updatedAt: String?

    var isBuiltin: Bool { kind == "builtin" }

    static func from(_ value: JSONValue) -> ProfileTabDto? {
        guard let id = value["id"]?.string, let kind = value["kind"]?.string,
              let title = value["title"]?.string else { return nil }
        return ProfileTabDto(
            id: id, kind: kind,
            builtinKey: value["builtinKey"]?.string,
            title: title,
            icon: value["icon"]?.string,
            target: ProfileTabTarget.from(value["target"]),
            position: value["position"]?.int ?? 0,
            hidden: value["hidden"]?.bool ?? false,
            version: value["version"]?.int ?? 1,
            createdAt: value["createdAt"]?.string,
            updatedAt: value["updatedAt"]?.string
        )
    }

    static func decodeList(_ value: JSONValue?) -> [ProfileTabDto] {
        (value?.array ?? []).compactMap(ProfileTabDto.from)
            .sorted { $0.position != $1.position ? $0.position < $1.position : $0.id < $1.id }
    }
}

// MARK: - Endpoints

extension GreenfieldClient {
    // Assembly profiles (nine endpoints, DESIGN §5)

    func listAssemblyProfiles() async throws -> (profiles: [ProfileAssemblySummary], activeProfileId: String?) {
        let value = try await authenticatedJSON("GET", path: "/v1/me/profiles")
        let profiles = (value["profiles"]?.array ?? []).compactMap(ProfileAssemblySummary.from)
        return (profiles, value["activeProfileId"]?.string)
    }

    func createAssemblyProfile(name: String) async throws -> ProfileAssemblyDetail {
        let value = try await authenticatedJSON(
            "POST", path: "/v1/me/profiles", body: .object(["name": .string(name)])
        )
        guard let detail = ProfileAssemblyDetail.from(value) else { throw APIError.invalidResponse }
        return detail
    }

    /// Import: `package` is the parsed package document. The caller reads
    /// the file itself (with the 256 KiB guard) so the bytes the user
    /// picked are the bytes posted; the server re-validates everything.
    func importAssemblyProfile(name: String, package: JSONValue) async throws -> ProfileAssemblyDetail {
        let value = try await authenticatedJSON(
            "POST", path: "/v1/me/profiles",
            body: .object(["name": .string(name), "package": package])
        )
        guard let detail = ProfileAssemblyDetail.from(value) else { throw APIError.invalidResponse }
        return detail
    }

    func duplicateAssemblyProfile(name: String, fromProfileId: String) async throws -> ProfileAssemblyDetail {
        let value = try await authenticatedJSON(
            "POST", path: "/v1/me/profiles",
            body: .object(["name": .string(name), "fromProfileId": .string(fromProfileId)])
        )
        guard let detail = ProfileAssemblyDetail.from(value) else { throw APIError.invalidResponse }
        return detail
    }

    func assemblyProfile(id: String) async throws -> ProfileAssemblyDetail {
        let value = try await authenticatedJSON("GET", path: "/v1/me/profiles/\(id)")
        guard let detail = ProfileAssemblyDetail.from(value) else { throw APIError.invalidResponse }
        return detail
    }

    /// Section-replace PATCH with optimistic concurrency. Only the keys
    /// supplied are sent; each supplied section replaces the stored one.
    func patchAssemblyProfile(
        id: String, name: String? = nil, visibility: String? = nil,
        identity: ProfilePackageIdentity? = nil, assembly: ProfilePackageAssembly? = nil,
        settings: ProfilePackageSettings? = nil, expectedVersion: Int? = nil
    ) async throws -> ProfileAssemblyDetail {
        var body: [String: JSONValue] = [:]
        if let name { body["name"] = .string(name) }
        if let visibility { body["visibility"] = .string(visibility) }
        if let identity { body["identity"] = identity.jsonValue }
        if let assembly { body["assembly"] = assembly.jsonValue }
        if let settings { body["settings"] = settings.jsonValue }
        if let expectedVersion { body["expectedVersion"] = .number(Double(expectedVersion)) }
        let value = try await authenticatedJSON("PATCH", path: "/v1/me/profiles/\(id)", body: .object(body))
        guard let detail = ProfileAssemblyDetail.from(value) else { throw APIError.invalidResponse }
        return detail
    }

    func deleteAssemblyProfile(id: String) async throws {
        _ = try await authenticatedJSON("DELETE", path: "/v1/me/profiles/\(id)")
    }

    func activateAssemblyProfile(id: String) async throws -> ProfileAssemblyDetail {
        let value = try await authenticatedJSON("POST", path: "/v1/me/profiles/\(id)/activate")
        guard let detail = ProfileAssemblyDetail.from(value) else { throw APIError.invalidResponse }
        return detail
    }

    /// The exact bytes of the exported `modula.profile` document: the raw
    /// envelope's `data` member, sliced — never re-serialised (DESIGN §7).
    func exportAssemblyProfileData(id: String) async throws -> Data {
        try await authenticatedExportData(path: "/v1/me/profiles/\(id)/export")
    }

    func publicAssemblies(handle: String) async throws -> [PublicAssemblySummary] {
        let escaped = handle.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? handle
        let value = try await authenticatedJSON("GET", path: "/v1/profiles/\(escaped)/assemblies")
        return (value["profiles"]?.array ?? []).compactMap(PublicAssemblySummary.from)
    }

    func forkAssemblyProfile(handle: String, sourceProfileId: String, name: String?) async throws -> ProfileAssemblyDetail {
        let escaped = handle.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? handle
        var body: [String: JSONValue] = ["sourceProfileId": .string(sourceProfileId)]
        if let name { body["name"] = .string(name) }
        let value = try await authenticatedJSON("POST", path: "/v1/profiles/\(escaped)/fork", body: .object(body))
        guard let detail = ProfileAssemblyDetail.from(value) else { throw APIError.invalidResponse }
        return detail
    }

    // Custom profile tabs (DESIGN §10.2)

    func listOwnProfileTabs() async throws -> [ProfileTabDto] {
        let value = try await authenticatedJSON("GET", path: "/v1/me/profile-tabs")
        return ProfileTabDto.decodeList(value["tabs"])
    }

    func createProfileTab(kind: String, title: String, icon: String?, target: ProfileTabTarget) async throws -> ProfileTabDto {
        var body: [String: JSONValue] = ["kind": .string(kind), "title": .string(title), "target": target.jsonValue]
        if let icon { body["icon"] = .string(icon) }
        let value = try await authenticatedJSON("POST", path: "/v1/me/profile-tabs", body: .object(body))
        guard let tab = value["tab"].flatMap(ProfileTabDto.from) else { throw APIError.invalidResponse }
        return tab
    }

    func patchProfileTab(
        id: String, title: String? = nil, icon: String?? = nil,
        target: ProfileTabTarget? = nil, hidden: Bool? = nil, expectedVersion: Int
    ) async throws -> ProfileTabDto {
        var body: [String: JSONValue] = ["expectedVersion": .number(Double(expectedVersion))]
        if let title { body["title"] = .string(title) }
        if let icon { body["icon"] = icon.map(JSONValue.string) ?? .null }
        if let target { body["target"] = target.jsonValue }
        if let hidden { body["hidden"] = .bool(hidden) }
        let value = try await authenticatedJSON("PATCH", path: "/v1/me/profile-tabs/\(id)", body: .object(body))
        guard let tab = value["tab"].flatMap(ProfileTabDto.from) else { throw APIError.invalidResponse }
        return tab
    }

    /// Full order rewrite: the server requires every owned tab id exactly
    /// once, built-ins included, and rewrites positions atomically.
    func reorderProfileTabs(tabIds: [String]) async throws -> [ProfileTabDto] {
        let value = try await authenticatedJSON(
            "POST", path: "/v1/me/profile-tabs/order",
            body: .object(["tabIds": .array(tabIds.map(JSONValue.string))])
        )
        return ProfileTabDto.decodeList(value["tabs"])
    }

    func deleteProfileTab(id: String) async throws {
        _ = try await authenticatedJSON("DELETE", path: "/v1/me/profile-tabs/\(id)")
    }

    // Live stores the applier drives (DESIGN §4/§7): Board layout,
    // appearance and app preferences stay per-account on the server; a
    // profile is a named snapshot over them.

    func boardLayout() async throws -> (boardWidgetIds: [String], version: Int) {
        let value = try await authenticatedJSON("GET", path: "/v1/board/layout")
        return ((value["boardWidgetIds"]?.array ?? []).compactMap(\.string), value["version"]?.int ?? 1)
    }

    func patchBoardLayout(boardWidgetIds: [String], expectedVersion: Int) async throws -> Int {
        let value = try await authenticatedJSON(
            "PATCH", path: "/v1/board/layout",
            body: .object([
                "boardWidgetIds": .array(boardWidgetIds.map(JSONValue.string)),
                "expectedVersion": .number(Double(expectedVersion)),
            ])
        )
        return value["version"]?.int ?? expectedVersion + 1
    }

    func serverAppearance() async throws -> ProfilePackageAppearance? {
        let value = try await authenticatedJSON("GET", path: "/v1/accounts/me/appearance")
        return ProfilePackageAppearance.from(value)
    }

    func patchServerAppearance(_ appearance: ProfilePackageAppearance) async throws {
        _ = try await authenticatedJSON(
            "PATCH", path: "/v1/accounts/me/appearance", body: appearance.jsonValue
        )
    }

    func serverAppPreferences() async throws -> [String: JSONValue] {
        let value = try await authenticatedJSON("GET", path: "/v1/accounts/me/app-preferences")
        if case .object(let raw) = value["preferences"] { return raw }
        return [:]
    }

    func patchServerAppPreferences(_ preferences: [String: JSONValue]) async throws {
        _ = try await authenticatedJSON(
            "PATCH", path: "/v1/accounts/me/app-preferences", body: .object(preferences)
        )
    }
}
