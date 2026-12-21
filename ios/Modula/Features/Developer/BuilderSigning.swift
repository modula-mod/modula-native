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
