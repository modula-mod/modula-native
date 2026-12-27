import Foundation

/// Local inspection only. Neither selecting an archive nor reading a manifest
/// can create a product, launch JS, install, sign or change server visibility.
struct StudioPackage: Identifiable, Equatable, Sendable {
    struct BundleInfo: Equatable, Sendable {
        let platform: String
        let path: String
        let size: Int
        let digest: String
    }
    static let kinds = ["module", "panel", "game", "game-module", "widget", "addon", "plugin", "function",
                        "tool", "connector", "theme", "extension", "integration", "backend-service",
                        "backend-engine", "service", "engine"]
    let id: String
    let name: String
    let version: String
    let kind: String
    let publisher: String
    let repository: String
    let mode: String
    let sdk: String
    let bundles: [BundleInfo]
    let bundleHash: String
    let archiveHash: String?
    let checkedFiles: Int
    var runtime: String { mode == "react-native" ? "React Native · MPS 1.1" : "\(mode.capitalized) · MPS 1.0" }

    static func bytes(_ url: URL, limit: Int) throws -> Data {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard url.isFileURL else { throw StudioFailure.file }
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard values.isRegularFile == true, let size = values.fileSize, size > 0, size <= limit
        else { throw StudioFailure.file }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        guard let data = try handle.read(upToCount: limit + 1), data.count == size else { throw StudioFailure.file }
        return data
    }

    static func read(_ url: URL) async throws -> [Self] {
        try await Task.detached(priority: .userInitiated) {
            let ext = url.pathExtension.lowercased()
            guard ["json", "modula", "tgz"].contains(ext) else { throw StudioFailure.file }
            let data = try bytes(url, limit: ext == "json" ? 512 * 1024 : WebGamePackage.maximumCompressedBytes)
            if ext == "json" { return try manifests(data) }
            return [try check(data)]
        }.value
    }

    static func manifests(_ data: Data) throws -> [Self] {
        guard data.count <= 512 * 1024, let row = try? JSONDecoder().decode(JSONValue.self, from: data)
        else { throw StudioFailure.file }
        let items = row.studioText("schema") == "modula.product-list.1" ? row.studioRows("products") : [row]
        guard (1...20).contains(items.count) else { throw StudioFailure.file }
        let result = try items.map { try Self($0) }
        guard Set(result.map(\.id)).count == result.count else { throw StudioFailure.file }
        return result
    }

    /// Release tarballs add one common directory. Keep the original archive
    /// digest, and never merge two competing sets of paths.
    static func packageFiles(_ members: [String: Data]) throws -> [String: Data] {
        let prefix = "package/"
        guard members["package/modula.product.json"] != nil else { return members }
        guard members.keys.allSatisfy({ $0.hasPrefix(prefix) && $0.count > prefix.count })
        else { throw StudioFailure.package }
        return Dictionary(uniqueKeysWithValues: members.map { (String($0.key.dropFirst(prefix.count)), $0.value) })
    }

    static func check(_ archive: Data) throws -> Self {
        try check(archive, main: nil)
    }

    struct MainReference: Sendable {
        let commit: String
        let channel: String
        let releaseTag: String?
    }

    static func check(_ archive: Data, main: MainReference?) throws -> Self {
        guard archive.count <= WebGamePackage.maximumCompressedBytes,
              archive.starts(with: [0x1f, 0x8b]) else { throw StudioFailure.package }
        let digest = WebGamePackage.digest(archive)
        // The archive hash identifies this local selection. It is not a trusted signature.
        guard let files = try? packageFiles(WebGamePackage.members(archive: archive, expectedSha256: digest)),
              let manifest = files["modula.product.json"], manifest.count <= 512 * 1024,
              let hashes = files["hashes.json"], hashes.count <= 512 * 1024,
              let root = try? JSONDecoder().decode(JSONValue.self, from: manifest),
              let inventory = try? JSONDecoder().decode(JSONValue.self, from: hashes),
              inventory.studioText("algorithm") == "sha256", case let .object(list) = inventory["files"],
              list.count == files.count - 1 else { throw StudioFailure.package }
        for (path, data) in files where path != "hashes.json" {
            guard list[path]?.string == WebGamePackage.digest(data) else { throw StudioFailure.package }
        }
        let result = try Self(root, archiveHash: digest, count: list.count)
        if let main {
            guard let meta = files["main.json"], meta.count <= 512 * 1024,
                  let source = try? JSONDecoder().decode(JSONValue.self, from: meta),
                  source.studioText("builder") == "modula.studio.main.1",
                  source.studioText("branch") == "main",
                  source.studioText("repository") == result.repository,
                  source.studioText("commit") == main.commit,
                  root["source"]?.studioText("commit") == main.commit,
                  root["release"]?.studioText("channel") == main.channel else { throw StudioFailure.changed }
            if let tag = main.releaseTag {
                guard main.channel == "beta", root["identity"]?.studioText("status") == "beta",
                      root["identity"]?.studioText("visibility") == "beta",
                      let bytes = files["module.manifest.json"], bytes.count <= 512 * 1024,
                      let adapter = try? JSONDecoder().decode(JSONValue.self, from: bytes),
                      adapter["source"]?.studioText("commit") == main.commit,
                      adapter["source"]?.studioText("repository") == result.repository,
                      adapter["source"]?.studioText("releaseTag") == tag,
                      adapter.studioText("moduleId") == result.id, adapter.studioText("version") == result.version
                else { throw StudioFailure.changed }
            }
        }
        guard !result.bundles.isEmpty, let rn = root["frontend"]?["reactNative"] else { throw StudioFailure.package }
        var pending = Set(files.keys.filter { $0.hasPrefix("frontend/react-native/") })
        for item in rn.studioRows("files") {
            let path = item.studioText("path")
            guard pending.remove(path) != nil, let bytes = files[path],
                  item["sizeBytes"]?.number == Double(bytes.count), list[path]?.string == item["sha256"]?.string
            else { throw StudioFailure.package }
        }
        guard pending.isEmpty else { throw StudioFailure.package }
        let metro = "var __BUNDLE_START_TIME__=globalThis.nativePerformanceNow?nativePerformanceNow():Date.now(),__DEV__=false,"
        for bundle in result.bundles {
            guard let bytes = files[bundle.path], bytes.count == bundle.size, list[bundle.path]?.string == bundle.digest,
                  !bytes.contains(0), let text = String(data: bytes, encoding: .utf8),
                  text.contains("ModulaContributionRoot"), bundle.platform == "web" || text.hasPrefix(metro)
            else { throw StudioFailure.package }
        }
        return result
    }

    private init(_ root: JSONValue, archiveHash: String? = nil, count: Int = 0) throws {
        func text(_ item: JSONValue?, _ limit: Int) throws -> String {
            guard let value = item?.string, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  value.count <= limit, value.rangeOfCharacter(from: .controlCharacters) == nil,
                  !value.unicodeScalars.contains(where: { $0.properties.isBidiControl }) else { throw StudioFailure.file }
            return value
        }
        let identity = root["identity"]
        id = try text(identity?["id"], 128)
        name = try text(identity?["displayName"], 120)
        kind = try text(identity?["kind"], 32)
        version = try text(identity?["version"], 64)
        publisher = try text(root["publisher"]?["id"], 120)
        repository = try StudioInput.repository(text(root["source"]?["repository"], 300))
        guard root["source"]?["provider"]?.string == "github",
              id.wholeMatch(of: /[a-z][a-z0-9]*([.-][a-z0-9]+)+/) != nil,
              publisher.wholeMatch(of: /[a-z0-9][a-z0-9._-]*/) != nil else { throw StudioFailure.file }
        self.archiveHash = archiveHash
        checkedFiles = count
        let front = root["frontend"]
        mode = front?.studioText("mode") ?? "none"
        if root.studioText("schema") == "modula.product.1.0" {
            guard Self.kinds.contains(kind), mode != "react-native", front?["reactNative"] == nil,
                  root["productStandard"] == nil || root["productStandard"]?.string == "1.0" else { throw StudioFailure.file }
            (bundles, bundleHash, sdk) = ([], "", "")
            return
        }
        guard root.studioText("schema") == "modula.product.1.1", root.studioText("productStandard") == "1.1",
              mode == "react-native", let rn = front?["reactNative"], rn.studioText("contractVersion") == "1.0.0",
              rn["entry"]?["rootComponent"]?.string == "ModulaContributionRoot",
              rn.studioText("nativeCode") == "none", rn.studioText("network") == "none",
              let versions = rn["versions"], versions.studioText("bridge") == "0.1.0",
              versions.studioText("react") == "19.2.3", versions.studioText("reactNative") == "0.87.1",
              versions.studioText("reactNativeWeb") == "0.22.0" else { throw StudioFailure.package }
        sdk = versions.studioText("moduleSdk")
        let surface = rn.studioText("kind")
        let embedded = ["addon", "extension"].contains(kind) && ["tab", "panel"].contains(surface) &&
            root.studioRows("contributions").contains { row in
                [row.studioText("kind"), row.studioText("placement")].contains {
                    $0 == surface || (surface == "tab" && $0 == "navigation.tab")
                }
            }
        guard sdk.wholeMatch(of: /[0-9]{1,6}\.[0-9]{1,6}\.[0-9]{1,6}/) != nil,
              ["module", "panel", "tab"].contains(surface), surface == kind || embedded else { throw StudioFailure.package }
        var paths = Set<String>()
        bundles = try ["ios", "android", "web"].map { platform in
            let media = platform == "web" ? "react-native-web" : "react-native"
            guard let item = rn["bundles"]?[platform], let size = item["sizeBytes"]?.number,
                  size >= 1, size <= 12_000_000, size.rounded() == size,
                  item.studioText("mediaType") == "application/vnd.modula.\(media)+javascript",
                  let path = item["path"]?.string,
                  path.wholeMatch(of: /frontend\/react-native\/bundles\/[a-zA-Z0-9._-]+\.js/) != nil,
                  paths.insert(path.lowercased()).inserted,
                  let hash = item["sha256"]?.string, hash.wholeMatch(of: /[a-f0-9]{64}/) != nil
            else { throw StudioFailure.package }
            return BundleInfo(platform: platform, path: path, size: Int(size), digest: hash)
        }
        let record = bundles.map { "\($0.platform) \($0.digest) \($0.size)\n" }.joined()
        bundleHash = WebGamePackage.digest(Data(record.utf8))
        guard root["release"]?["provenance"]?["frontendSha256"]?.string == bundleHash else { throw StudioFailure.package }
    }
}
