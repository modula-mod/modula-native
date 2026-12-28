import Foundation

struct StudioRecipe: Sendable, Equatable {
    var kind = "module"
    var title = ""
    var publisher = ""
    var product = ""
    var repository = ""
    var version = "0.1.0-beta.1"
    var lines = ""
    var contact = ""
    var notes = ""
    var deviceTest = false
    var buildVersion: String { deviceTest ? "0.0.0" : version }

    var rows: [String] {
        lines.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    func request(beta: Bool) throws -> [String: JSONValue] {
        guard ["module", "panel"].contains(kind), !publisher.isEmpty, !product.isEmpty,
              GreenfieldClient.modulePath(product) == product, !title.isEmpty, title.utf16.count <= 72,
              title == title.trimmingCharacters(in: .whitespacesAndNewlines),
              !beta || !deviceTest,
              deviceTest || version.wholeMatch(of: /(?:0|[1-9][0-9]{0,6})(?:\.(?:0|[1-9][0-9]{0,6})){2}-beta\.(?:0|[1-9][0-9]{0,6})/) != nil,
              (1...32).contains(rows.count), rows.allSatisfy({ $0.utf16.count <= 140 }),
              !beta || (contact.hasPrefix("https://") && notes.trimmingCharacters(in: .whitespaces).count >= 20)
        else { throw StudioFailure.identifier }
        return ["beta": .bool(beta), "recipe": .object([
            "kind": .string(kind), "title": .string(title), "publisherId": .string(publisher),
            "productId": .string(product), "repository": .string(try StudioInput.repository(repository)),
            "version": .string(buildVersion), "contact": .string(deviceTest ? "" : contact.trimmingCharacters(in: .whitespacesAndNewlines)),
            "notes": .string(deviceTest ? "" : notes.trimmingCharacters(in: .whitespacesAndNewlines)),
            "items": .array(rows.map(JSONValue.string))
        ])]
    }
}

struct StudioBuild: Sendable {
    let recipe: StudioRecipe
    let item: StudioPackage
    let bytes: Data
    let commit: String
    let releaseTag: String
    let releaseDigest: String
    let review: String?
    let actor: String

    init(_ response: JSONValue, recipe: StudioRecipe, beta: Bool, actor: String) throws {
        let encoded = response.studioText("archive")
        guard !actor.isEmpty, encoded.utf8.count <= 10_000_000, let data = Data(base64Encoded: encoded) else {
            throw StudioFailure.package
        }
        let checked = try StudioPackage.check(data)
        guard checked.archiveHash == response.studioText("sha256"), checked.id == recipe.product,
              checked.name == recipe.title, checked.version == recipe.buildVersion, checked.kind == recipe.kind,
              checked.publisher == recipe.publisher, checked.repository == (try StudioInput.repository(recipe.repository))
        else { throw StudioFailure.changed }
        if recipe.deviceTest {
            guard !beta, checked.readiness?.privateDevelopment == true, response["reviewSha256"] == nil,
                  response["releaseTag"] == nil, response["packageSha256"] == nil, response["commit"] == nil
            else { throw StudioFailure.changed }
            #if DEBUG
            guard checked.localCopy != nil else { throw StudioFailure.package }
            #endif
        }
        commit = response.studioText("commit")
        releaseTag = response.studioText("releaseTag")
        releaseDigest = response.studioText("packageSha256")
        if beta {
            let hash = response.studioText("reviewSha256")
            guard hash.wholeMatch(of: /[a-f0-9]{64}/) != nil,
                  releaseDigest.wholeMatch(of: /[a-f0-9]{64}/) != nil,
                  commit.wholeMatch(of: /[a-f0-9]{40}/) != nil,
                  releaseTag == recipe.product + "-v" + recipe.version else { throw StudioFailure.digest }
            review = hash
        } else {
            review = nil
        }
        self.recipe = recipe
        self.actor = actor
        item = checked
        bytes = data
    }

    func submission(_ current: StudioRecipe, account: String) throws -> [String: JSONValue] {
        guard let review, recipe == current, actor == account else { throw StudioFailure.changed }
        var body = try recipe.request(beta: true)
        body["reviewSha256"] = .string(review)
        return body
    }
}

/// Only the product ID goes to the builder. The app cannot choose a branch,
/// substitute a commit or supply release bytes or credentials.
struct StudioMainSource: Equatable, Sendable {
    let product: BuilderProduct
    let account: String
    let repositories: Set<String>

    init(_ detail: JSONValue, product: BuilderProduct, account: String) throws {
        guard !account.isEmpty, product.state == "ACTIVE", ["BETA", "PRIVATE"].contains(product.visibility),
              GreenfieldClient.modulePath(product.id) == product.id, let row = detail["product"],
              row.studioText("ownerAccountId") == account, row.studioText("productId") == product.id,
              row.studioText("publisherId") == product.publisher, row.studioText("state") == product.state,
              row.studioText("visibility") == product.visibility else { throw StudioFailure.changed }
        let verified = detail.studioRows("sources").filter {
            $0.studioText("product_id") == product.id && $0.studioText("state") == "ACTIVE" &&
            $0.studioText("default_branch") == "main" && !$0.studioText("signing_verified_at").isEmpty
        }
        guard !verified.isEmpty else { throw StudioFailure.mainSource }
        self.product = product
        self.account = account
        repositories = Set(try verified.map { try StudioInput.repository($0.studioText("repository")) })
    }

    func request(beta: Bool) -> [String: JSONValue] {
        ["mainProductId": .string(product.id), "beta": .bool(beta)]
    }
}

struct StudioMainBuild: Sendable {
    let source: StudioMainSource
    let item: StudioPackage
    let bytes: Data
    let commit: String
    let releaseTag: String?
    let releaseDigest: String
    let review: String?

    init(_ row: JSONValue, source: StudioMainSource, beta: Bool) throws {
        let encoded = row.studioText("archive")
        let revision = row.studioText("commit")
        let tag = row.studioText("releaseTag")
        let digest = row.studioText("packageSha256")
        let consent = row.studioText("reviewSha256")
        guard row.studioText("productId") == source.product.id, encoded.utf8.count <= 67_108_864,
              let data = Data(base64Encoded: encoded), revision.wholeMatch(of: /[a-f0-9]{40}/) != nil,
              !beta || (tag == "modula-main-" + revision + "-" + tag.suffix(64) &&
                        tag.suffix(64).wholeMatch(of: /[a-f0-9]{64}/) != nil &&
                        digest.wholeMatch(of: /[a-f0-9]{64}/) != nil &&
                        consent.wholeMatch(of: /[a-f0-9]{64}/) != nil)
        else { throw StudioFailure.digest }
        let checked = try StudioPackage.check(data, main: .init(commit: revision,
            channel: row.studioText("channel"), releaseTag: beta ? tag : nil))
        guard checked.archiveHash == row.studioText("sha256"), checked.id == source.product.id,
              checked.name == row.studioText("title"), checked.version == row.studioText("version"),
              checked.kind == row.studioText("kind"), ["module", "panel"].contains(checked.kind),
              checked.publisher == source.product.publisher, checked.repository == row.studioText("repository"),
              source.repositories.contains(checked.repository) else { throw StudioFailure.changed }
        self.source = source
        bytes = data
        item = checked
        commit = revision
        releaseTag = beta ? tag : nil
        releaseDigest = digest
        review = beta ? consent : nil
    }

    func submission(account: String) throws -> [String: JSONValue] {
        guard source.account == account, let review else { throw StudioFailure.changed }
        var body = source.request(beta: true)
        body["reviewSha256"] = .string(review)
        return body
    }
}
