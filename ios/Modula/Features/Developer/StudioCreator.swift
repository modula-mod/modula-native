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

    var rows: [String] {
        lines.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    func request(beta: Bool) throws -> [String: JSONValue] {
        guard ["module", "panel"].contains(kind), !publisher.isEmpty, !product.isEmpty,
              GreenfieldClient.modulePath(product) == product, !title.isEmpty, title.utf16.count <= 72,
              title == title.trimmingCharacters(in: .whitespacesAndNewlines),
              version.wholeMatch(of: /(?:0|[1-9][0-9]{0,6})(?:\.(?:0|[1-9][0-9]{0,6})){2}-beta\.(?:0|[1-9][0-9]{0,6})/) != nil,
              (1...32).contains(rows.count), rows.allSatisfy({ $0.utf16.count <= 140 }),
              !beta || (contact.hasPrefix("https://") && notes.trimmingCharacters(in: .whitespaces).count >= 20)
        else { throw StudioFailure.identifier }
        return ["beta": .bool(beta), "recipe": .object([
            "kind": .string(kind), "title": .string(title), "publisherId": .string(publisher),
            "productId": .string(product), "repository": .string(try StudioInput.repository(repository)),
            "version": .string(version), "contact": .string(contact.trimmingCharacters(in: .whitespacesAndNewlines)),
            "notes": .string(notes.trimmingCharacters(in: .whitespacesAndNewlines)),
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
              checked.name == recipe.title, checked.version == recipe.version, checked.kind == recipe.kind,
              checked.publisher == recipe.publisher, checked.repository == (try StudioInput.repository(recipe.repository))
        else { throw StudioFailure.changed }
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
