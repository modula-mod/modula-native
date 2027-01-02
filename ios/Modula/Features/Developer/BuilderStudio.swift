import Foundation

/// Server counts cover the full board. Filtering only ever sees owned products.
struct StudioOverview: Equatable, Sendable {
    let builds: Int
    let releases: Int
    let reviews: Int
    let testers: Int

    init?(_ board: JSONValue, account: String) {
        guard BuilderProduct.owned(on: board, by: account) != nil else { return nil }
        func count(_ key: String) -> Int? {
            guard case .number(let value) = board["counts"]?[key], value >= 0 else { return nil }
            return Int(exactly: value)
        }
        guard let builds = count("builds"), let releases = count("releases"),
              let reviews = count("pendingReviews"), let testers = count("testers") else { return nil }
        self.builds = builds
        self.releases = releases
        self.reviews = reviews
        self.testers = testers
    }

    static func filter(_ owned: [BuilderProduct], search: String) -> [BuilderProduct] {
        let term = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return owned }
        return owned.filter { item in
            [item.name, item.id, item.publisher, item.state, item.visibility].contains {
                $0.localizedCaseInsensitiveContains(term)
            }
        }
    }
}

/// These are presentation hints. The API checks the bound account, session,
/// step-up, grant and candidate on every privileged operation.
enum StudioTool: String, CaseIterable, Identifiable, Hashable, Sendable {
    case overview, programme, publishing, packages, codes, accounts, builders, grants, approval, recovery, verification, security, guide
    var id: String { rawValue }

    var label: String {
        switch self {
        case .overview: "Overview"
        case .programme: "Builder Programme"
        case .publishing: "My publishing"
        case .packages: "Packages"
        case .codes: "Install codes"
        case .accounts: "Accounts"
        case .builders: "Builder governance"
        case .grants: "Signing grants"
        case .approval: "Release approval"
        case .recovery: "Vault recovery"
        case .verification: "Identity verification"
        case .security: "Security"
        case .guide: "Step-by-step guide"
        }
    }

    var icon: String {
        switch self {
        case .overview: "house"
        case .programme: "person.crop.circle.badge.checkmark"
        case .publishing: "shippingbox"
        case .packages: "shippingbox.and.arrow.backward"
        case .codes: "ticket"
        case .accounts: "person.text.rectangle"
        case .builders: "person.2"
        case .grants: "key"
        case .approval: "checkmark.seal"
        case .recovery: "lock.shield"
        case .verification: "person.text.rectangle.fill"
        case .security: "lock"
        case .guide: "book"
        }
    }

    func visible(to handle: String) -> Bool {
        let handle = handle.lowercased()
        switch self {
        case .accounts, .recovery, .verification: return handle == "modula.digital"
        case .builders, .grants: return handle == "modula.digital" || handle == "muse"
        case .approval: return handle == "modula.digital" || handle == "nicola"
        default: return true
        }
    }

    /// The browser only gets this fixed origin and an allowlisted destination.
    /// No account, bearer, MFA response or local file is forwarded.
    var consoleURL: URL {
        let base = URL(string: "https://sign.modula.digital/")!
        switch self {
        case .verification: return URL(string: "https://verify.modula.digital/")!
        case .overview: return base
        case .accounts, .guide: return base.appendingPathComponent(rawValue)
        default: return base.appending(queryItems: [URLQueryItem(name: "tab", value: rawValue)])
        }
    }
}

enum StudioFailure: Error, LocalizedError {
    case identifier, changed, reason, package, proof, digest, invitation, file, account, pair, distribution, mainSource

    var errorDescription: String? {
        switch self {
        case .identifier: "Check the identifier or GitHub owner/repository."
        case .changed: "The selection changed. Reload it and review the current details."
        case .reason: "Add an audit reason of at least eight characters. Omit secrets."
        case .package: "The package, file inventory or declared bundles don’t match. Choose the original MPS 1.1 development archive."
        case .mainSource: "Open Product setup and verify your GitHub repository on the main branch."
        case .proof: "Select an active account other than yourself and check its eligibility."
        case .digest: "Review the exact candidate and provide a valid evidence reference."
        case .invitation: "Choose 1–90 days and 1–1,000 uses."
        case .file: "Choose an original modula.product.json or an MPS 1.1 .modula or .tgz file."
        case .account: "This session changed. Reopen Developer Studio."
        case .pair: "Choose the original .tgz and .provenance.json together. Check the names, release details and package checksum."
        case .distribution: "Couldn’t match this version with an eligible, verified release. Check the product, permissions and device version in Product Hub."
        }
    }
}

enum StudioInput {
    static func cursor(_ value: String?) -> String {
        guard let value, !value.isEmpty, let cursor = value.addingPercentEncoding(withAllowedCharacters: .alphanumerics)
        else { return "" }
        return "&cursor=" + cursor
    }

    static func id(_ value: String) throws -> String {
        let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.wholeMatch(of: /[a-zA-Z0-9][a-zA-Z0-9._-]{0,179}/) != nil,
              !text.contains("..") else { throw StudioFailure.identifier }
        return text
    }

    static func repository(_ input: String) throws -> String {
        var name = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let prefix = "https://github.com/"
        if name.lowercased().hasPrefix(prefix) { name.removeFirst(prefix.count) }
        if name.hasSuffix("/") { name.removeLast() }
        if name.hasSuffix(".git") { name.removeLast(4) }
        guard name.wholeMatch(of: /[a-zA-Z0-9][a-zA-Z0-9-]{0,38}\/[a-zA-Z0-9_.-]{1,100}/) != nil,
              !name.hasSuffix("/."), !name.hasSuffix("/..") else { throw StudioFailure.identifier }
        return name
    }

    static func reason(_ value: String) throws -> JSONValue {
        let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (8...500).contains(clean.count) else { throw StudioFailure.reason }
        return .string(clean)
    }

    static func grant(publisher: String, account: String, actor: String, firstParty: Bool,
                      probation: Bool, reason: String) throws -> [String: JSONValue] {
        let target = try id(account)
        guard !actor.isEmpty, target.lowercased() != actor.lowercased(), !(firstParty && probation) else {
            throw StudioFailure.proof
        }
        return ["publisherId": .string(try id(publisher)), "accountId": .string(target),
                "firstPartyAuthorized": .bool(firstParty), "probationary": .bool(probation),
                "reason": try self.reason(reason)]
    }

    static func invitation(days: Int, limit: Int, release: String, now: Date = Date()) throws -> [String: JSONValue] {
        guard (1...90).contains(days), (1...1000).contains(limit) else { throw StudioFailure.invitation }
        var body: [String: JSONValue] = ["maxUses": .number(Double(limit)), "maxAccounts": .number(Double(limit)),
            "expiresAt": .string(ISO8601DateFormatter().string(from: now.addingTimeInterval(Double(days) * 86400)))]
        if !release.isEmpty { body["developerReleaseId"] = .string(try id(release)) }
        return body
    }

    static func freshHealth(_ sample: JSONValue, now: Date) -> Bool {
        guard let time = sample["observedAt"]?.number, time.isFinite, time.rounded() == time,
              ["active", "sealed", "standby", "uninitialized", "unknown"].contains(sample["vault"]?.string),
              ["present", "unavailable", "unknown"].contains(sample["credential"]?.string) else { return false }
        let age = now.timeIntervalSince1970 * 1000 - time
        return age >= -5000 && age < 90000
    }
}

extension JSONValue {
    func studioText(_ key: String) -> String { self[key]?.string ?? "" }
    func studioRows(_ key: String) -> [JSONValue] { self[key]?.array ?? [] }

    var studioDescription: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        guard let bytes = try? encoder.encode(self) else { return "" }
        return String(decoding: bytes, as: UTF8.self)
    }
}

struct StudioCandidate: Equatable, Sendable {
    let job: String
    let row: JSONValue
    var digest: String { row.studioText("approval_candidate_sha256") }
    var path: String { "/v1/admin/signing/approval-candidates/" + job }

    init(_ row: JSONValue, job: String) throws {
        guard job.wholeMatch(of: /prj_[0-9a-f-]{36}/) != nil, row.studioText("job_id") == job,
              !row.studioText("module_id").isEmpty, !row.studioText("publisher_id").isEmpty,
              !row.studioText("created_by_account_id").isEmpty else { throw StudioFailure.changed }
        self.row = row
        self.job = job
    }

    func canApprove(actor: String) -> Bool {
        guard !actor.isEmpty, row.studioText("created_by_account_id").lowercased() != actor.lowercased(),
              row.studioText("state") == "awaiting_approval", row["approval_sha256"] == .null,
              row.studioText("artifact_sha256").wholeMatch(of: /[a-f0-9]{64}/) != nil,
              digest.wholeMatch(of: /[a-f0-9]{64}/) != nil,
              !row.studioText("source_commit").isEmpty, !row.studioText("source_repository").isEmpty,
              !row.studioText("release_tag").isEmpty, case .object(let facts) = row["approval_candidate_facts"],
              !facts.isEmpty, let permissions = row["permission_delta"], permissions != .null else { return false }
        return true
    }

    func approval(actor: String, reviewed: Bool, evidence: String) throws -> [String: JSONValue] {
        let ref = evidence.trimmingCharacters(in: .whitespacesAndNewlines)
        guard reviewed, canApprove(actor: actor),
              ref.wholeMatch(of: /[A-Za-z0-9][A-Za-z0-9._:\/@+-]{2,239}/) != nil else { throw StudioFailure.digest }
        return ["candidateSha256": .string(digest), "evidenceReference": .string(ref)]
    }
}

extension BuilderSession {
    func studioWrite(_ path: String, method: String = "POST", _ fields: [String: JSONValue] = [:]) async throws -> JSONValue {
        try Task.checkCancellation()
        guard await client.isCurrent(binding) else { throw StudioFailure.account }
        let response = try await client.authenticatedJSON(method, path: path,
            body: method == "DELETE" ? nil : .object(fields), idempotencyKey: UUID().uuidString, expectedAccount: binding)
        guard await client.isCurrent(binding) else { throw StudioFailure.account }
        return response
    }

    func decide(_ candidate: StudioCandidate, invalidate: Bool, reviewed: Bool, note: String) async throws {
        let body: [String: JSONValue]
        if invalidate {
            guard reviewed, candidate.row.studioText("state") == "ready_for_signing",
                  !candidate.row.studioText("approval_sha256").isEmpty else { throw StudioFailure.changed }
            body = ["reason": try StudioInput.reason(note)]
        } else {
            body = try candidate.approval(actor: binding.accountID, reviewed: reviewed, evidence: note)
        }
        guard try await read(candidate.path) == candidate.row else { throw StudioFailure.changed }
        _ = try await studioWrite(candidate.path + (invalidate ? "/invalidate" : "/approve"), body)
    }
}

/// Account lookup uses camel case. Publisher history uses database field names.
/// Each view supplies the independently selected account or publisher to bind the row.
struct StudioGrantRecord: Identifiable, Equatable, Sendable {
    enum Source { case account(String), publisher(String) }
    enum Transition: String { case suspend, resume, revoke }
    let id: String
    let publisher: String
    let grantee: String
    let kind: String
    let firstParty: Bool
    let state: String
    let until: String
    let expiry: Date?

    init?(_ row: JSONValue, source: Source) {
        let account, owner, grant: String
        switch source {
        case .account(let selected):
            account = selected
            owner = row.studioText("publisherId")
            grant = row.studioText("grantId")
            kind = row.studioText("kind")
            firstParty = row["firstPartyAuthorized"]?.bool == true
            state = row.studioText("state")
            until = row.studioText("validUntil")
        case .publisher(let selected):
            account = row.studioText("account_id")
            owner = row.studioText("publisher_id")
            guard owner == selected, row["closed_at"] != nil else { return nil }
            grant = row.studioText("grant_id")
            kind = row.studioText("grant_kind")
            firstParty = row["first_party_authorized"]?.bool == true
            state = row["closed_at"] == .null ? row.studioText("state") : "CLOSED"
            until = row.studioText("valid_until")
        }
        guard [account, owner, grant].allSatisfy({ (try? StudioInput.id($0)) == $0 }) else { return nil }
        id = grant
        publisher = owner
        grantee = account
        let date = ISO8601DateFormatter()
        date.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        expiry = date.date(from: until) ?? ISO8601DateFormatter().date(from: until)
    }

    func status(at now: Date) -> String {
        guard state == "ACTIVE" || state == "SUSPENDED" else { return state }
        guard let expiry else { return "UNKNOWN" }
        return now < expiry ? state : "EXPIRED"
    }

    func transitions(actor: String, at now: Date) -> [Transition] {
        guard !actor.isEmpty, actor.lowercased() != grantee.lowercased() else { return [] }
        switch status(at: now) {
        case "ACTIVE": return [.suspend, .revoke]
        case "SUSPENDED": return [.resume, .revoke]
        default: return []
        }
    }

    func matches(_ query: String, at now: Date) -> Bool {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty || [grantee, id, publisher, status(at: now)].contains { $0.localizedCaseInsensitiveContains(text) }
    }
}

enum StudioAccountTab: String, CaseIterable {
    case profile = "Profile", membership = "Membership", publishers = "Publisher access"
    case grants = "Signing grants", inventory = "Inventory"
}

enum StudioInventory: String, CaseIterable {
    case products, installedModules, modulePermissions, organisations, entitlements

    var title: String {
        switch self {
        case .products: "Products held"
        case .installedModules: "Installed modules"
        case .modulePermissions: "Module permissions"
        case .organisations: "Organisations"
        case .entitlements: "Entitlements"
        }
    }

    struct Item: Equatable {
        let name: String
        let details: String
    }

    func entries(in result: JSONValue, query: String) -> [Item] {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return result.studioRows(rawValue).compactMap { row -> Item? in
            let name: String
            var fields: [String]
            switch self {
            case .products:
                name = row.studioText("displayName")
                fields = ["productId", "publisherId", "kind", "state"].map { row.studioText($0) }
            case .installedModules:
                name = row.studioText("moduleId")
                fields = ["kind", "version", "status"].map { row.studioText($0) }
            case .modulePermissions:
                name = row.studioText("moduleId")
                fields = ["permission", "policyMode", "state"].map { row.studioText($0) }
                if let required = row["required"]?.bool { fields.append(required ? "Required" : "Optional") }
            case .organisations:
                name = row.studioText("displayName")
                fields = ["role", "state"].map { row.studioText($0) }
            case .entitlements:
                name = row.studioText("productId")
                fields = [row.studioText("source"), row.studioText("state")] + row.studioRows("capabilities").compactMap { $0.string }
            }
            let detail = fields.filter { !$0.isEmpty }.joined(separator: " · ")
            guard text.isEmpty || (name + " " + detail).localizedCaseInsensitiveContains(text) else { return nil }
            return Item(name: name, details: detail)
        }
    }
}

enum StudioRunnerAdvice: Equatable {
    case stale, uninitialized, sealed, unavailable, credential, ready

    init(sample: JSONValue?, at now: Date) {
        guard let sample, StudioInput.freshHealth(sample, now: now) else { self = .stale; return }
        switch sample.studioText("vault") {
        case "sealed": self = .sealed
        case "uninitialized": self = .uninitialized
        case "active": self = sample.studioText("credential") == "present" ? .ready : .credential
        default: self = .unavailable
        }
    }

    var guidance: String {
        switch self {
        case .stale: "No fresh report. Check the runner, clock and health volume, then try again in 30 seconds."
        case .uninitialized: "Stop and confirm the existing cluster and storage with its custodians. Do not initialize a new Vault."
        case .sealed: "Ask the custodians to unseal the existing cluster on the trusted console. Keep the key and policy unchanged."
        case .unavailable: "Confirm the active node, private connection and trusted certificate. Check status again."
        case .credential: "On the trusted operator console, check Vault Agent authentication. Wait for a new runner report."
        case .ready: "Vault is active and the credential file is present. Verify a release receipt to confirm that signing works."
        }
    }
}
