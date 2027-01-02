import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// This login grants GitHub reads only. GreenField independently verifies the
/// challenge and the exact release. No GitHub token goes to GreenField.
struct StudioGitHub: Sendable {
    enum Failure: Error, LocalizedError {
        case configuration, denied, expired, throttled, response, unavailable, changed, repository, manifest, limited, proof
        var errorDescription: String? {
            switch self {
            case .configuration: "GitHub sign-in needs a registered GitHub App with device sign-in enabled."
            case .denied: "You declined the GitHub request. No account was connected."
            case .expired: "Your GitHub authorization expired or was revoked. Sign in again."
            case .throttled: "GitHub asked us to wait. Try again later."
            case .response: "Couldn’t verify GitHub’s response. Try again."
            case .unavailable: "Couldn’t reach GitHub. Check your connection and try again."
            case .changed: "The linked account or repository changed. Refresh before continuing."
            case .repository: "Check the repository name, access and default branch. Archived repositories can’t be connected."
            case .manifest: "Check that modula.product.json is at the repository root and names this repository."
            case .proof: "The proof at this commit is missing or doesn’t match the current product, source and challenge."
            case .limited: "Too many results to load at once. Find the repository by its full name."
            }
        }
    }

    struct Pending: Sendable {
        let userCode: String
        let expires: Date
        fileprivate let deviceCode: String
        fileprivate let interval: Int
    }

    struct Credential: Codable, Equatable, Sendable {
        let clientID: String
        let userID: Int64
        let login: String
        let expires: Date
        fileprivate let token: String
        func usable(for client: String, now: Date) -> Bool {
            !client.isEmpty && client == clientID && userID > 0 && !login.isEmpty &&
            expires > now && token.hasPrefix("ghu_") && token.utf8.count <= 512
        }
    }

    struct Repository: Decodable, Equatable, Identifiable, Sendable {
        let id: Int64
        let fullName: String
        let branch: String
        let isPrivate: Bool
        private enum CodingKeys: String, CodingKey {
            case id, fullName = "full_name", branch = "default_branch", isPrivate = "private", archived, disabled
        }
        init(from decoder: Decoder) throws {
            let item = try decoder.container(keyedBy: CodingKeys.self)
            id = try item.decode(Int64.self, forKey: .id)
            fullName = try item.decode(String.self, forKey: .fullName)
            branch = try item.decode(String.self, forKey: .branch)
            isPrivate = try item.decode(Bool.self, forKey: .isPrivate)
            let archived = try item.decode(Bool.self, forKey: .archived)
            let disabled = try item.decode(Bool.self, forKey: .disabled)
            guard !archived, !disabled, id > 0, (try? StudioInput.repository(fullName)) == fullName,
                  !branch.isEmpty, branch.utf8.count <= 120,
                  branch.rangeOfCharacter(from: .controlCharacters) == nil else { throw Failure.repository }
        }
    }

    struct LinkedSession: Codable, Sendable {
        let credential: Credential
        let account: String
        let session: String

        func matches(_ id: String, sessionID: String, clientID: String, now: Date) -> Bool {
            account == id && session == sessionID && credential.usable(for: clientID, now: now)
        }
    }

    static let deviceURL = URL(string: "https://github.com/login/device")!
    static let settingsURL = URL(string: "https://github.com/settings/connections/applications")!
    static var installationsURL: URL {
        if let slug = Bundle.main.object(forInfoDictionaryKey: "ModulaGitHubAppSlug") as? String,
           slug.wholeMatch(of: /[a-z0-9][a-z0-9-]{0,62}/) != nil {
            return URL(string: "https://github.com/apps/\(slug)/installations/new")!
        }
        return URL(string: "https://github.com/settings/installations")!
    }

    let clientID: String
    typealias Send = @Sendable (URLRequest, Int) async throws -> (Int, Data)
    private let send: Send
    private let now: @Sendable () -> Date
    private let wait: @Sendable (Int) async throws -> Void

    init(clientID: String? = Bundle.main.object(forInfoDictionaryKey: "ModulaGitHubClientID") as? String,
         send: @escaping Send = StudioGitHub.transport,
         now: @escaping @Sendable () -> Date = { Date() },
         wait: @escaping @Sendable (Int) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }) {
        self.clientID = clientID?.wholeMatch(of: /Iv[A-Za-z0-9._-]{12,61}/) == nil ? "" : (clientID ?? "")
        self.send = send
        self.now = now
        self.wait = wait
    }

    static func transport(_ request: URLRequest, limit: Int) async throws -> (Int, Data) {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.httpShouldSetCookies = false
        config.timeoutIntervalForResource = 35
        let session = URLSession(configuration: config, delegate: RedirectRefusingDelegate(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        #if canImport(FoundationNetworking)
        let (body, response) = try await session.data(for: request)
        guard body.count <= limit else { throw Failure.response }
        #else
        let (stream, response) = try await session.bytes(for: request)
        guard response.expectedContentLength <= limit else { throw Failure.response }
        var body = Data()
        for try await byte in stream {
            guard body.count < limit else { throw Failure.response }
            body.append(byte)
        }
        #endif
        guard let http = response as? HTTPURLResponse, http.url == request.url else { throw Failure.response }
        return (http.statusCode, body)
    }

    private func request(_ path: String, fields: [URLQueryItem]? = nil, token: String? = nil,
                         manifest: Bool = false) async throws -> Data {
        try Task.checkCancellation()
        let origin = fields == nil ? "https://api.github.com" : "https://github.com"
        guard path.hasPrefix("/"), !path.contains(".."), let url = URL(string: origin + path),
              url.scheme == "https", url.host == (fields == nil ? "api.github.com" : "github.com"),
              fields == nil || token == nil else { throw Failure.response }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.setValue("Modula-Developer-Studio", forHTTPHeaderField: "User-Agent")
        if let fields {
            guard !clientID.isEmpty else { throw Failure.configuration }
            request.httpMethod = "POST"
            var form = URLComponents()
            form.queryItems = [URLQueryItem(name: "client_id", value: clientID)] + fields
            request.httpBody = form.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B").data(using: .utf8)
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            request.setValue("application/json", forHTTPHeaderField: "Accept")
        } else {
            request.setValue(manifest ? "application/vnd.github.raw+json" : "application/vnd.github+json",
                             forHTTPHeaderField: "Accept")
            request.setValue("2026-03-10", forHTTPHeaderField: "X-GitHub-Api-Version")
            if let token { request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
        }
        let limit = manifest ? 512 * 1024 : fields == nil ? 3 * 1024 * 1024 : 16384
        let response: (Int, Data)
        do { response = try await send(request, limit) }
        catch is CancellationError { throw CancellationError() }
        catch let failure as Failure { throw failure }
        catch { throw Failure.unavailable }
        try Task.checkCancellation()
        guard response.1.count <= limit else { throw Failure.response }
        switch response.0 {
        case 200: return response.1
        case 401: throw Failure.expired
        case 404, 403: throw manifest ? Failure.manifest : Failure.repository
        case 429: throw Failure.throttled
        default: throw Failure.response
        }
    }

    private func decode<T: Decodable>(_ type: T.Type, _ data: Data) throws -> T {
        do { return try JSONDecoder().decode(type, from: data) }
        catch let failure as Failure { throw failure }
        catch { throw Failure.response }
    }

    func begin() async throws -> Pending {
        struct Reply: Decodable {
            let user_code: String, device_code: String, verification_uri: String
            let expires_in: Int, interval: Int
        }
        let data = try await request("/login/device/code", fields: [.init(name: "scope", value: "offline_access")])
        let value = try decode(Reply.self, data)
        guard value.verification_uri == Self.deviceURL.absoluteString,
              value.user_code.wholeMatch(of: /[A-Z0-9]{4}-[A-Z0-9]{4}/) != nil,
              value.device_code.wholeMatch(of: /[A-Za-z0-9_-]{40}/) != nil,
              (1...1800).contains(value.expires_in), (1...120).contains(value.interval)
        else { throw Failure.response }
        return Pending(userCode: value.user_code, expires: now().addingTimeInterval(Double(value.expires_in)),
                       deviceCode: value.device_code, interval: value.interval)
    }

    private struct User: Decodable { let id: Int64, login: String }
    private func user(_ token: String) async throws -> User {
        let value = try decode(User.self, await request("/user", token: token))
        guard value.id > 0, value.login.wholeMatch(of: /[a-zA-Z0-9][a-zA-Z0-9_-]{0,99}/) != nil
        else { throw Failure.response }
        return value
    }

    func authorize(_ pending: Pending) async throws -> Credential {
        struct Reply: Decodable {
            let error: String?, access_token: String?, token_type: String?, expires_in: Int?, interval: Int?
        }
        var delay = pending.interval
        while now() < pending.expires {
            try await wait(delay)
            try Task.checkCancellation()
            guard now() < pending.expires else { throw Failure.expired }
            let data = try await request("/login/oauth/access_token", fields: [
                .init(name: "device_code", value: pending.deviceCode),
                .init(name: "grant_type", value: "urn:ietf:params:oauth:grant-type:device_code")
            ])
            let reply = try decode(Reply.self, data)
            switch reply.error {
            case "authorization_pending": continue
            case "slow_down":
                delay = max(delay + 5, reply.interval ?? 0)
                guard delay <= 300 else { throw Failure.throttled }
                continue
            case "expired_token", "incorrect_device_code": throw Failure.expired
            case "access_denied": throw Failure.denied
            case "device_flow_disabled", "incorrect_client_credentials": throw Failure.configuration
            case nil: break
            default: throw Failure.response
            }
            guard let token = reply.access_token, token.wholeMatch(of: /ghu_[a-zA-Z0-9_.-]{16,508}/) != nil,
                  reply.token_type?.lowercased() == "bearer", let lifetime = reply.expires_in, lifetime > 0,
                  now() < pending.expires else { throw Failure.response }
            let identity = try await user(token)
            return Credential(clientID: clientID, userID: identity.id, login: identity.login,
                              expires: now().addingTimeInterval(Double(min(lifetime, 28800))), token: token)
        }
        throw Failure.expired
    }

    private struct InstallationList: Decodable {
        struct Installation: Decodable { let id: Int64, suspended_at: String? }
        let installations: [Installation]
    }
    private struct RepositoryList: Decodable {
        struct Item: Decodable {
            let repository: Repository?
            init(from decoder: Decoder) throws { repository = try? Repository(from: decoder) }
        }
        let repositories: [Item]
    }

    /// Build every URL locally. Never follow a Link header to a new origin.
    func repositories(_ credential: Credential) async throws -> [Repository] {
        let token = try valid(credential)
        guard try await user(token).id == credential.userID else { throw Failure.changed }
        var repos = [Int64: Repository]()
        var seen = Set<Int64>()
        var pages = 0
        for page in 1...4 {
            let result = try await request("/user/installations?per_page=100&page=\(page)", token: token)
            let installs = try decode(InstallationList.self, result).installations
            for installation in installs where installation.id > 0 && installation.suspended_at == nil {
                guard seen.insert(installation.id).inserted else { continue }
                var next = 1
                while true {
                    pages += 1
                    guard pages <= 32 else { throw Failure.limited }
                    let data = try await request("/user/installations/\(installation.id)/repositories?per_page=100&page=\(next)",
                                                 token: try valid(credential))
                    let items = try decode(RepositoryList.self, data).repositories
                    for item in items.compactMap(\.repository) { repos[item.id] = item }
                    guard items.count == 100 else { break }
                    next += 1
                }
            }
            if installs.count < 100 { break }
            if page == 4 { throw Failure.limited }
        }
        return repos.values.sorted { $0.fullName.localizedStandardCompare($1.fullName) == .orderedAscending }
    }

    func publicRepositories(owner: String) async throws -> [Repository] {
        let handle = owner.trimmingCharacters(in: .whitespacesAndNewlines)
        guard handle.wholeMatch(of: /[a-zA-Z0-9][a-zA-Z0-9-]{0,38}/) != nil else { throw Failure.repository }
        var result = [Int64: Repository]()
        for page in 1...10 {
            let data = try await request("/users/\(handle)/repos?type=owner&per_page=100&sort=updated&page=\(page)")
            let items = try decode([RepositoryList.Item].self, data)
            for item in items.compactMap(\.repository) where !item.isPrivate {
                guard item.fullName.lowercased().hasPrefix(handle.lowercased() + "/") else { throw Failure.changed }
                result[item.id] = item
            }
            if items.count < 100 { return result.values.sorted { $0.fullName.localizedStandardCompare($1.fullName) == .orderedAscending } }
        }
        throw Failure.limited
    }

    /// The phone can preview control of an exact commit. The independent
    /// operator still verifies it using the server's own GitHub connection.
    func checkProof(_ row: JSONValue, productID: String, credential: Credential?) async throws -> String {
        struct Commit: Decodable { let sha: String }
        struct File: Decodable { let type: String, size: Int, encoding: String, content: String }
        struct Proof: Decodable { let productId: String, sourceConnectionId: String, challenge: String }
        let branch = row.studioText("default_branch")
        guard row.studioText("product_id") == productID, !productID.isEmpty,
              row.studioText("provider") == "github", row.studioText("state") == "ACTIVE",
              !row.studioText("signing_challenge").isEmpty, !row.studioText("source_connection_id").isEmpty,
              !branch.isEmpty, branch.utf8.count <= 120, !branch.contains(".."),
              let ref = branch.addingPercentEncoding(withAllowedCharacters: .alphanumerics) else { throw Failure.proof }
        let repo = try await resolve(row.studioText("repository"), using: credential)
        if let identifier = row["repository_id"]?.string, identifier != String(repo.id) { throw Failure.changed }
        let token = try credential.map(valid)
        let commit = try decode(Commit.self, await request("/repos/\(repo.fullName)/commits/\(ref)", token: token))
        guard commit.sha.wholeMatch(of: /[a-f0-9]{40}/) != nil else { throw Failure.proof }
        let path = "/repos/\(repo.fullName)/contents/.well-known/modula-signing-source.json?ref=" + commit.sha
        let file = try decode(File.self, await request(path, token: token))
        guard file.type == "file", file.encoding == "base64", (1...4096).contains(file.size),
              let data = Data(base64Encoded: file.content.filter { !$0.isWhitespace }), data.count == file.size,
              let proof = try? JSONDecoder().decode(Proof.self, from: data),
              proof.productId == productID, proof.sourceConnectionId == row.studioText("source_connection_id"),
              proof.challenge == row.studioText("signing_challenge") else { throw Failure.proof }
        return commit.sha
    }

    static func sourceFields(repository: String, branch: String, selected: Repository?) throws -> [String: JSONValue] {
        let fullName = try StudioInput.repository(repository)
        let ref = branch.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !ref.isEmpty, ref.utf8.count <= 120, !ref.contains(".."),
              ref.rangeOfCharacter(from: .controlCharacters) == nil else { throw Failure.repository }
        var result: [String: JSONValue] = ["provider": .string("github"), "repository": .string(fullName), "defaultBranch": .string(ref)]
        if let selected {
            guard selected.fullName == fullName, selected.branch == ref else { throw Failure.changed }
            result["repositoryId"] = .string(String(selected.id))
        }
        return result
    }

    private func valid(_ credential: Credential) throws -> String {
        guard credential.usable(for: clientID, now: now()) else { throw Failure.expired }
        return credential.token
    }

    func resolve(_ input: String, using credential: Credential? = nil, expected: Repository? = nil) async throws -> Repository {
        let name = try StudioInput.repository(input)
        let data = try await request("/repos/" + name, token: try credential.map(valid))
        let repo = try decode(Repository.self, data)
        guard repo.fullName.lowercased() == name.lowercased(), !repo.isPrivate || credential != nil,
              expected == nil || repo == expected else { throw Failure.changed }
        return repo
    }

    func manifests(for repo: Repository, using credential: Credential?) async throws -> [StudioPackage] {
        let current = try await resolve(repo.fullName, using: credential, expected: repo)
        let data = try await request("/repos/\(current.fullName)/contents/modula.product.json",
                                     token: try credential.map(valid), manifest: true)
        guard let items = try? StudioPackage.manifests(data),
              items.allSatisfy({ $0.repository.lowercased() == repo.fullName.lowercased() }) else { throw Failure.manifest }
        return items
    }
}
