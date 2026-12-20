import Foundation

/// A match is a local consistency check. It conveys no release authority.
struct StudioReleasePair: Equatable, Sendable {
    let product: String
    let version: String
    let repository: String
    let tag: String
    let commit: String
    let digest: String
    let byteCount: Int

    static func read(_ files: [URL]) async throws -> Self {
        try await Task.detached(priority: .userInitiated) {
            guard files.count == 2, let pack = files.first(where: { $0.lastPathComponent.hasSuffix(".tgz") }),
                  let sidecar = files.first(where: { $0.lastPathComponent.hasSuffix(".provenance.json") })
            else { throw StudioFailure.pair }
            let data = try StudioPackage.bytes(sidecar, limit: 256 * 1024)
            let bytes = try StudioPackage.bytes(pack, limit: WebGamePackage.maximumCompressedBytes)
            return try Self(pack: bytes, filename: pack.lastPathComponent, provenance: data, sidecar: sidecar.lastPathComponent)
        }.value
    }

    init(pack: Data, filename: String, provenance: Data, sidecar: String) throws {
        guard !pack.isEmpty, pack.count <= WebGamePackage.maximumCompressedBytes, filename.hasSuffix(".tgz"),
              provenance.count <= 256 * 1024, let row = try? JSONDecoder().decode(JSONValue.self, from: provenance),
              row.studioText("packageFile") == filename,
              let id = (row["productId"] ?? row["moduleId"])?.string, GreenfieldClient.modulePath(id) == id,
              row["moduleId"] == nil || row["moduleId"] == .string(id),
              let version = row["version"]?.string, version.wholeMatch(of: /[a-zA-Z0-9][a-zA-Z0-9.+-]{0,63}/) != nil,
              let tag = row["releaseTag"]?.string, tag.wholeMatch(of: /[a-zA-Z0-9][a-zA-Z0-9._-]{0,199}/) != nil,
              sidecar == tag + ".provenance.json", let commit = row["releaseCommit"]?.string,
              commit.wholeMatch(of: /[a-f0-9]{40}/) != nil, let digest = row["packageChecksum"]?.string,
              digest == WebGamePackage.digest(pack) else { throw StudioFailure.pair }
        self.product = id
        self.version = version
        self.repository = try StudioInput.repository(row.studioText("repository"))
        self.tag = tag
        self.commit = commit
        self.digest = digest
        byteCount = pack.count
    }

    func compare(_ descriptor: JSONValue, root: JSONValue) throws {
        // The install lock can name an individual runtime asset. The provenance
        // checksum covers the entire module-package, which includes that asset.
        let files = descriptor.studioRows("artifacts")
        let archives = files.filter { $0["kind"] == .string("module-package") }
        guard archives.count == 1, let archive = archives.first, archive["immutable"] == .bool(true),
              archive["digest"] == .string(digest), archive["size"] == .number(Double(byteCount)),
              let asset = root["artifact"], let assetDigest = asset["sha256"]?.string,
              InstallDescriptorVerifier.isHex64(assetDigest), let size = asset["compressedSizeBytes"]?.number, size > 0,
              descriptor.studioText("moduleId") == product, descriptor.studioText("version") == version,
              descriptor.studioText("releaseId") == root.studioText("releaseId"),
              descriptor["revoked"] == .bool(false), descriptor["trust"]?["publisherVerified"] == .bool(true),
              descriptor["trust"]?["verified"] == .bool(true), descriptor["trust"]?["signerRevoked"] == .bool(false),
              descriptor["trust"]?["signatureState"] == .string("verified"),
              descriptor["signature"]?["algorithm"] == .string("Ed25519"),
              descriptor["signature"]?["keyId"] == root["signature"]?["keyId"],
              descriptor["signature"]?["signature"] == root["signature"]?["signature"],
              descriptor.studioText("packageDigest") == digest,
              files.contains(where: {
                  $0["immutable"] == .bool(true) && $0["digest"] == .string(assetDigest) && $0["size"] == .number(size)
              }), descriptor["provenance"]?["commit"] == .string(commit),
              descriptor["provenance"]?["releaseTag"] == .string(tag),
              descriptor["provenance"]?["repository"]?.string?.lowercased() == repository.lowercased()
        else { throw StudioFailure.distribution }
    }
}

struct StudioPlan: Sendable {
    let packages: [JSONValue]
    let compressed: Int
    let installed: Int
    let hash: String
    let root: JSONValue
    let descriptorPath: String

    static func version(_ text: String) -> Bool {
        text.utf8.count <= 64 &&
            text.wholeMatch(of: /[0-9]+\.[0-9]+\.[0-9]+(-[a-zA-Z0-9.-]+)?(\+[a-zA-Z0-9.-]+)?/) != nil
    }

    // The host's canonical encoder expects safe integer counts.
    private static func safe(_ value: JSONValue) -> Bool {
        switch value {
        case .array(let items): return items.allSatisfy(safe)
        case .object(let map): return map.values.allSatisfy(safe)
        case .number(let n): return n.rounded() == n && abs(n) <= 9_007_199_254_740_991
        default: return true
        }
    }

    init(_ response: JSONValue, id: String, version: String, platform: String, host: String) throws {
        guard GreenfieldClient.modulePath(id) == id, Self.version(version), Self.version(host),
              ["ios", "android", "web"].contains(platform),
              let lock = response["lock"], lock["schemaVersion"] == .string("modula.package-lock.1"),
              lock["requested"] == .array([.string(id)]), Self.safe(lock),
              let hash = response["lockSha256"]?.string, CanonicalJSON.sha256Hex(lock) == hash,
              let rows = lock["packages"]?.array, (1...128).contains(rows.count),
              let compressed = lock["aggregateCompressedBytes"]?.int, compressed > 0,
              let installed = lock["aggregateInstalledEstimateBytes"]?.int, installed > 0
        else { throw StudioFailure.distribution }
        // iOS uses the same full parser as Product Hub. Other targets are a read-only preview.
        if platform == "ios", PackageInstallPlan(json: response, requested: id) == nil { throw StudioFailure.distribution }
        let ids = Set(rows.map { $0.studioText("packageId") })
        guard ids.count == rows.count else { throw StudioFailure.distribution }
        for item in rows {
            let name = item.studioText("packageId")
            let release = item.studioText("releaseId")
            let current = item.studioText("version")
            guard item["schemaVersion"] == .string("modula.package.1"), Self.version(current),
                  name.wholeMatch(of: /[a-z0-9][a-z0-9._-]{0,179}/) != nil,
                  release == "module-release:\(name):\(current)" || release.wholeMatch(of: /[a-zA-Z0-9_-]{1,256}/) != nil,
                  item.studioRows("platforms").contains(.string(platform)),
                  let deps = item["dependencies"]?.array, deps.allSatisfy({ ids.contains($0.studioText("packageId")) }),
                  let artifact = item["artifact"], InstallDescriptorVerifier.isHex64(artifact.studioText("sha256")),
                  let bytes = artifact["compressedSizeBytes"]?.int, bytes > 0,
                  item["signature"]?["algorithm"] == .string("Ed25519"),
                  let key = item["signature"]?["keyId"]?.string, !key.isEmpty,
                  let signature = item["signature"]?["signature"]?.string, InstallDescriptorVerifier.isEd25519Signature(signature),
                  item["trust"]?["verified"] == .bool(true), item["trust"]?["publisherVerified"] == .bool(true),
                  item["trust"]?["revoked"] == .bool(false) else { throw StudioFailure.distribution }
        }
        guard let root = rows.first(where: { $0.studioText("packageId") == id }), root["version"] == .string(version)
        else { throw StudioFailure.distribution }
        self.hash = hash
        self.root = root
        packages = rows
        self.compressed = compressed
        self.installed = installed
        let release = root.studioText("releaseId")
        descriptorPath = "/v1/registry/releases/\(release)/descriptor?platform=\(platform)&hostVersion=" +
            host.replacingOccurrences(of: "+", with: "%2B")
    }
}

/// Only a current, approved installation permits export. Server-provided URLs are never followed.
struct StudioDownload: Equatable, Sendable {
    let digest: String
    let size: Int
    let release: String
    let name: String
    let key: String

    init(_ installed: JSONValue, descriptor: JSONValue) throws {
        let id = installed.studioText("moduleId")
        let version = installed.studioText("version")
        guard GreenfieldClient.modulePath(id) == id, version.wholeMatch(of: /[a-zA-Z0-9][a-zA-Z0-9.+-]{0,63}/) != nil,
              installed["status"] == .string("enabled"), installed["permissionReviewRequired"] == .bool(false),
              !installed.studioText("installationId").isEmpty, descriptor["installationId"] == installed["installationId"],
              descriptor["enabled"] == .bool(true), descriptor["launchEligible"] == .bool(true),
              descriptor["moduleId"] == .string(id), let row = descriptor["currentRelease"],
              row["moduleId"] == .string(id), row["version"] == .string(version), row["revoked"] == .bool(false),
              let release = row["releaseId"]?.string, !release.isEmpty,
              descriptor["permissionReview"]?["releaseId"] == .string(release),
              descriptor["permissionReview"]?["status"] == .string("approved"),
              row["trust"]?["verified"] == .bool(true), row["trust"]?["signerRevoked"] == .bool(false),
              row["trust"]?["signatureState"] == .string("verified"), row["signature"]?["algorithm"] == .string("Ed25519"),
              let key = row["signature"]?["keyId"]?.string, !key.isEmpty,
              let digest = row["packageDigest"]?.string, InstallDescriptorVerifier.isHex64(digest)
        else { throw StudioFailure.distribution }
        let items = row.studioRows("artifacts").filter { $0["kind"] == .string("module-package") }
        guard items.count == 1, let file = items.first, file["immutable"] == .bool(true),
              file["digestAlgorithm"] == .string("sha256"), file["digest"] == .string(digest),
              file["access"] == .string("installation"), let size = file["size"]?.number,
              size.rounded() == size, size >= 1, size <= Double(WebGamePackage.maximumCompressedBytes)
        else { throw StudioFailure.distribution }
        self.release = release
        self.digest = digest
        self.size = Int(size)
        self.key = key
        name = "\(id)-\(version).tgz"
    }
}

extension BuilderSession {
    func previewPlan(id: String, version: String, platform: String, host: String, pair: StudioReleasePair?) async throws -> StudioPlan {
        guard GreenfieldClient.modulePath(id) == id, StudioPlan.version(version), StudioPlan.version(host),
              ["ios", "web", "android"].contains(platform), pair == nil || (pair?.product == id && pair?.version == version)
        else { throw StudioFailure.distribution }
        let result = try await studioWrite("/v1/modules/\(id)/package-install-plan", [
            "version": .string(version), "platform": .string(platform), "hostVersion": .string(host)
        ])
        let plan = try StudioPlan(result, id: id, version: version, platform: platform, host: host)
        if let pair { try pair.compare(try await read(plan.descriptorPath), root: plan.root) }
        return plan
    }

    func exportInstalled(_ item: JSONValue) async throws -> (StudioDownload, Data) {
        guard let id = GreenfieldClient.modulePath(item.studioText("moduleId")) else { throw StudioFailure.identifier }
        let path = "/v1/modules/\(id)/installation-descriptor?platform=ios&hostVersion=\(ModulaHost.version)"
        let plan = try StudioDownload(item, descriptor: try await read(path))
        let data = try await client.downloadVerifiedArtifact(ref: "/v1/registry/artifacts/" + plan.digest,
            expectedSha256: plan.digest, maximumBytes: plan.size, expectedAccount: binding)
        guard data.count == plan.size, try await StudioDownload(item, descriptor: read(path)) == plan,
              await client.isCurrent(binding) else { throw StudioFailure.changed }
        return (plan, data)
    }
}
