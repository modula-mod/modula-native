import Foundation

/// A snapshot for the signed-in builder. The API remains authoritative for all actions.
struct BuilderProduct: Identifiable, Equatable, Sendable {
    let id: String
    let publisher: String
    let name: String
    let visibility: String
    let state: String

    static func owned(on board: JSONValue, by account: String) -> [Self]? {
        guard !account.isEmpty, board["profile"]?["accountId"]?.string == account,
              board["profile"]?["status"]?.string == "ACTIVE",
              board["programme"]?["state"]?.string == "ACTIVE",
              let products = board["products"]?.array else { return nil }
        return products.compactMap { row -> Self? in
            guard row["ownerAccountId"]?.string == account,
                  let id = row["productId"]?.string, GreenfieldClient.modulePath(id) == id,
                  let publisher = row["publisherId"]?.string, !publisher.isEmpty,
                  let name = row["displayName"]?.string,
                  let visibility = row["visibility"]?.string, let state = row["state"]?.string else { return nil }
            return Self(id: id, publisher: publisher, name: name, visibility: visibility, state: state)
        }
    }

    var base: String { "/v1/publisher/modules/\(id)" }

    func grant(in rows: JSONValue, at now: Date = Date()) -> String? {
        let dates = ISO8601DateFormatter()
        dates.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let active = (rows.array ?? []).filter { row in
            guard row["publisherId"]?.string == publisher, row["state"]?.string == "ACTIVE",
                  row["grantKind"]?.string == "STANDARD", row["closedAt"] == .null,
                  let start = dates.date(from: row["validFrom"]?.string ?? ""),
                  let end = dates.date(from: row["validUntil"]?.string ?? "") else { return false }
            return start <= now && now < end
        }
        guard active.count == 1, let grant = active.first?["grantId"]?.string, !grant.isEmpty else { return nil }
        return grant
    }
}

struct BuilderTag: Equatable, Identifiable, Sendable {
    let repository: String
    let tag: String
    let package: String
    var id: String { repository + ":" + tag }

    init?(_ row: JSONValue) {
        guard row["valid"]?.bool == true, row["hasProvenance"]?.bool == true,
              row["draft"]?.bool == false, row["existingJobId"] == .null,
              let source = row["repository"]?.string, !source.isEmpty,
              let tag = row["releaseTag"]?.string, !tag.isEmpty,
              let file = row["packageAssetName"]?.string, file.hasSuffix(".tgz") else { return nil }
        self.repository = source
        self.tag = tag
        self.package = file
    }
}

struct BuilderJob: Equatable, Identifiable, Sendable {
    enum Step: String { case validate, sign, publish }
    enum Control: String { case cancel, resume }
    var control: Control? {
        guard let actions = data["actions"], !["published", "conflicted"].contains(state) else { return nil }
        if state == "cancelled" { return actions["canResume"]?.bool == true ? .resume : nil }
        return actions["canCancel"]?.bool == true ? .cancel : nil
    }
    let id: String
    let tag: String
    let source: String
    let state: String
    let data: JSONValue
    var path: String { "/v1/publisher/release-jobs/\(id)" }
    var digest: String? { data["artifactSha256"]?.string }
    var approval: String? { data["signing"]?["approval"]?["sha256"]?.string }
    var permissions: [JSONValue] { data["preview"]?["permissions"]?.array ?? [] }
    var reviewRequired: Bool { data["permissionDelta"]?["reviewRequired"]?.bool == true }

    init?(_ row: JSONValue, for product: BuilderProduct) {
        guard row["moduleId"]?.string == product.id, row["publisherId"]?.string == product.publisher,
              let id = row["jobId"]?.string, id.wholeMatch(of: /prj_[0-9a-f-]{36}/) != nil,
              let tag = row["releaseTag"]?.string, let source = row["sourceRepository"]?.string,
              let state = row["state"]?.string else { return nil }
        self.id = id
        self.tag = tag
        self.source = source
        self.state = state
        self.data = row
    }

    func next(for product: BuilderProduct, grant: String?) -> Step? {
        guard product.state == "ACTIVE", data["moduleId"]?.string == product.id,
              data["publisherId"]?.string == product.publisher, let actions = data["actions"] else { return nil }
        if actions["canValidate"]?.bool == true,
           ["created", "signature_missing", "signature_invalid", "signing_failed", "validation_failed", "failed"].contains(state) {
            return .validate
        }
        let studioBeta = ["PRIVATE", "BETA"].contains(product.visibility) &&
            data["version"]?.string.flatMap { version in
                version.wholeMatch(of: /[0-9]+\.[0-9]+\.[0-9]+-beta\.[0-9]+/) != nil &&
                    tag == product.id + "-v" + version
            } == true
        guard grant?.isEmpty == false, product.visibility == "PUBLIC" || studioBeta,
              data["validation"]?["passed"]?.bool == true,
              let digest, digest.wholeMatch(of: /[0-9a-f]{64}/) != nil,
              let approval, approval.wholeMatch(of: /[0-9a-f]{64}/) != nil,
              let commit = data["sourceCommit"]?.string, !commit.isEmpty,
              let version = data["version"]?.string, !version.isEmpty,
              let preview = data["preview"], preview["digests"]?["package"]?.string == digest,
              preview["commit"]?.string == commit, preview["releaseTag"]?.string == tag,
              preview["identity"]?["moduleId"]?.string == product.id,
              preview["identity"]?["publisherId"]?.string == product.publisher,
              preview["permissions"]?.array != nil, permissions.allSatisfy({
                  $0["permission"]?.string != nil && $0["risk"]?.string != nil
              }) else { return nil }
        if state == "ready_for_signing", actions["canRequestSigning"]?.bool == true { return .sign }
        if state == "ready_for_review", actions["canPublish"]?.bool == true,
           data["signature"]?["state"]?.string == "verified",
           let receipt = data["signing"]?["receipt"], receipt["provider"]?.string == "VAULT_TRANSIT",
           receipt["approvalSha256"]?.string == approval, receipt["verifiedAt"]?.string != nil,
           receipt["grantId"]?.string == grant, let epoch = receipt["productEpoch"]?.number,
           epoch >= 0, epoch.rounded() == epoch {
            return .publish
        }
        return nil
    }
}

/// Keep the session generation as well as the account ID. A later sign-in cannot reuse a review.
struct BuilderSession: Sendable {
    enum Failure: Error { case changed }
    let client: GreenfieldClient
    let binding: GreenfieldClient.AccountBinding

    func read(_ path: String) async throws -> JSONValue {
        try await client.authenticatedJSON("GET", path: path, coalesceGET: false, expectedAccount: binding)
    }

    func products() async throws -> [BuilderProduct] {
        let board = try await read("/v1/developer/board")
        guard let products = BuilderProduct.owned(on: board, by: binding.accountID) else { throw Failure.changed }
        return products
    }

    func grant(for product: BuilderProduct) async throws -> String? {
        let rows = try await read("/v1/developer/signing-grants")
        return product.grant(in: rows)
    }

    func tags(for product: BuilderProduct) async throws -> [BuilderTag] {
        let rows = try await read(product.base + "/github-releases")
        return (rows.array ?? []).compactMap(BuilderTag.init)
    }

    func start(_ tag: BuilderTag, for product: BuilderProduct) async throws -> BuilderJob {
        guard product.state == "ACTIVE", try await products().contains(product),
              try await tags(for: product).contains(tag) else { throw Failure.changed }
        try Task.checkCancellation()
        let row = try await client.authenticatedJSON("POST", path: product.base + "/release-jobs",
            body: .object(["sourceRepository": .string(tag.repository), "releaseTag": .string(tag.tag)]),
            idempotencyKey: UUID().uuidString, expectedAccount: binding)
        guard let job = BuilderJob(row, for: product), job.tag == tag.tag, job.source == tag.repository else {
            throw Failure.changed
        }
        return job
    }

    func change(_ job: BuilderJob, for product: BuilderProduct, control: BuilderJob.Control) async throws -> BuilderJob {
        guard job.control == control, try await products().contains(product),
              try await BuilderJob(read(job.path), for: product) == job else { throw Failure.changed }
        let row = try await studioWrite(job.path + "/" + control.rawValue)
        guard let result = BuilderJob(row, for: product), result.id == job.id,
              result.tag == job.tag, result.source == job.source else { throw Failure.changed }
        return result
    }

    func advance(_ job: BuilderJob, for product: BuilderProduct, grantID: String?,
                 step: BuilderJob.Step, reviewed: Bool) async throws -> BuilderJob {
        guard (step == .validate || reviewed), try await products().contains(product),
              try await grant(for: product) == grantID else { throw Failure.changed }
        let fresh = try await read(job.path)
        guard BuilderJob(fresh, for: product) == job, job.next(for: product, grant: grantID) == step else {
            throw Failure.changed
        }
        try Task.checkCancellation()
        let body: JSONValue = (step != .validate && job.reviewRequired)
            ? .object(["permissionChangeAcknowledged": .bool(true)]) : .object([:])
        let row = try await client.authenticatedJSON("POST", path: job.path + "/" + step.rawValue,
            body: body, idempotencyKey: UUID().uuidString, expectedAccount: binding)
        guard let result = BuilderJob(row, for: product), result.id == job.id else { throw Failure.changed }
        return result
    }
}

/// A manually entered immutable release tag still goes to the registered-source
/// job endpoint. The private Studio reference namespace is never accepted here.
struct StudioReleaseReference: Equatable, Sendable {
    let repository: String
    let tag: String

    init?(_ repository: String, tag: String) {
        let value = tag.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let source = try? StudioInput.repository(repository),
              value.wholeMatch(of: /[A-Za-z0-9][A-Za-z0-9._\/-]{0,199}/) != nil,
              !value.contains(".."), !value.lowercased().hasPrefix("modula-main-") else { return nil }
        self.repository = source
        self.tag = value
    }

    func matches(_ row: JSONValue) -> Bool {
        row.studioText("repository").lowercased() == repository.lowercased() && row.studioText("releaseTag") == tag
    }

    func check(_ listing: [JSONValue]) throws -> BuilderTag? {
        let matches = listing.filter(self.matches)
        // The discovery endpoint returns the latest 30 releases per source.
        guard !matches.isEmpty else { return nil }
        guard matches.count == 1, let tag = BuilderTag(matches[0]) else { throw StudioFailure.changed }
        return tag
    }
}

struct StudioOwnedJob: Equatable {
    let product: BuilderProduct
    let job: BuilderJob

    init?(_ row: JSONValue, id: String, products: [BuilderProduct]) {
        let matches = products.filter {
            $0.state == "ACTIVE" && $0.id == row.studioText("moduleId") && $0.publisher == row.studioText("publisherId")
        }
        guard matches.count == 1, let parsed = BuilderJob(row, for: matches[0]), parsed.id == id else { return nil }
        product = matches[0]
        job = parsed
    }
}

extension BuilderSession {
    func newRelease(_ reference: StudioReleaseReference, for product: BuilderProduct) async throws -> BuilderJob {
        guard product.state == "ACTIVE", try await products().contains(product) else { throw Failure.changed }
        let listing = try await read(product.base + "/github-releases")
        guard let releases = listing.array else { throw Failure.changed }
        if let tag = try reference.check(releases) { return try await start(tag, for: product) }
        let detail = try await read("/v1/developer/products/" + product.id)
        guard detail["product"]?["ownerAccountId"]?.string == binding.accountID,
              detail["product"]?["productId"]?.string == product.id,
              detail["product"]?["publisherId"]?.string == product.publisher,
              detail["product"]?["state"]?.string == "ACTIVE",
              detail.studioRows("sources").contains(where: {
                  $0.studioText("product_id") == product.id && $0.studioText("provider") == "github" &&
                  $0.studioText("repository").lowercased() == reference.repository.lowercased() &&
                  $0.studioText("state") == "ACTIVE" && !$0.studioText("signing_verified_at").isEmpty
              }) else { throw Failure.changed }
        let row = try await studioWrite(product.base + "/release-jobs", [
            "sourceRepository": .string(reference.repository), "releaseTag": .string(reference.tag)
        ])
        guard let job = BuilderJob(row, for: product), job.tag == reference.tag,
              job.source.lowercased() == reference.repository.lowercased() else { throw Failure.changed }
        return job
    }
}

/// A read-only explanation of the server prerequisites, never an authorization.
/// The API independently checks the selected repository, product and grant again.
struct StudioSigningChecks: Sendable {
    let product: BuilderProduct
    let publisher: JSONValue?
    let sources: [JSONValue]
    let grants: JSONValue

    init(product: BuilderProduct, account: String, publishers: JSONValue, detail: JSONValue, grants: JSONValue) throws {
        guard !account.isEmpty, let item = detail["product"],
              item.studioText("productId") == product.id, item.studioText("publisherId") == product.publisher,
              item.studioText("ownerAccountId") == account, item.studioText("state") == product.state
        else { throw StudioFailure.changed }
        let matches = publishers.array?.filter { $0.studioText("publisherId") == product.publisher } ?? []
        self.product = product
        self.publisher = matches.count == 1 ? matches.first : nil
        self.sources = detail.studioRows("sources").filter { $0.studioText("product_id") == product.id }
        self.grants = grants
    }

    func issues(repository: String, now: Date = Date()) -> [String] {
        var issues = [String]()
        if publisher?.studioText("status") != "verified" || publisher?.studioText("verificationStatus") != "verified" {
            issues.append("Ask an operator to check the publisher link and verification.")
        }
        let prefix = product.id.split(separator: ".").prefix(2).joined(separator: ".")
        if publisher?.studioRows("namespaces").contains(where: {
            $0.studioText("namespace") == prefix && $0["verified"]?.bool == true
        }) != true { issues.append("Request verification for \(prefix).") }
        if product.state != "ACTIVE" { issues.append("Request activation and wait for an operator’s decision.") }
        if let source = try? StudioInput.repository(repository) {
            if !sources.contains(where: {
                $0.studioText("state") == "ACTIVE" && $0.studioText("provider") == "github" &&
                !$0.studioText("signing_verified_at").isEmpty &&
                (try? StudioInput.repository($0.studioText("repository")))?.lowercased() == source.lowercased()
            }) { issues.append("Connect \(source) and ask an operator to verify the control proof.") }
        } else { issues.append("Choose a release or enter its GitHub repository.") }
        if let grantID = product.grant(in: grants, at: now), let trust = publisher?["trustLevel"]?.string,
           let grant = grants.array?.first(where: { $0.studioText("grantId") == grantID }),
           grant["firstPartyAuthorized"]?.bool == (trust == "firstParty") {
            return issues
        }
        issues.append("Check signing access. A current standard grant with the correct publisher scope is required.")
        return issues
    }
}
