import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import Modula

private actor GitHubReplies {
    var replies: [(Int, String)]
    var requests: [URLRequest] = []
    var waits: [Int] = []

    init(_ values: [(Int, String)]) { replies = values }
    func delay(_ seconds: Int) { waits.append(seconds) }
    func send(_ request: URLRequest, _ limit: Int) throws -> (Int, Data) {
        requests.append(request)
        guard !replies.isEmpty else { throw StudioGitHub.Failure.response }
        let reply = replies.removeFirst()
        return (reply.0, Data(reply.1.utf8))
    }
}

@MainActor
final class StudioGitHubTests: XCTestCase {
    private let config = "Iv1." + String(repeating: "a", count: 16)
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let identity = #"{"id":42,"login":"test-builder"}"#
    private let repo = #"{"id":12,"full_name":"studio/meter","default_branch":"stable","private":false,"archived":false,"disabled":false}"#
    private let ticket = #"{"user_code":"ABCD-1234","device_code":"0000000000000000000000000000000000000000","verification_uri":"https://github.com/login/device","expires_in":900,"interval":5}"#
    private var token: String {
        let testValue = "ghu_" + String(repeating: "0", count: 36)
        return #"{"access_token":"\#(testValue)","token_type":"bearer","expires_in":3600}"#
    }
    private func api(_ replies: GitHubReplies) -> StudioGitHub {
        let fixed = now
        return StudioGitHub(clientID: config, send: { try await replies.send($0, $1) },
                            now: { fixed }, wait: { await replies.delay($0) })
    }

    private func denied(_ expected: StudioGitHub.Failure, _ body: () async throws -> Void) async {
        do { try await body(); XCTFail("Unexpected success") }
        catch let failure as StudioGitHub.Failure { XCTAssertEqual(failure, expected) }
        catch { XCTFail("Unexpected failure type") }
    }

    func testGitHubSignInPollsOnlyAtTheAllowedIntervalAndRestoresRepositories() async throws {
        let archived = repo.replacingOccurrences(of: #""archived":false"#, with: #""archived":true"#)
        let installs = #"{"installations":[{"id":8},{"id":11,"suspended_at":"yesterday"}]}"#
        let replies = GitHubReplies([
            (200, ticket), (200, #"{"error":"authorization_pending"}"#), (200, #"{"error":"slow_down"}"#),
            (200, token), (200, identity), (200, identity), (200, installs),
            (200, #"{"repositories":[\#(repo),\#(repo),\#(archived)]}"#)
        ])
        let client = api(replies)
        let pending = try await client.begin()
        XCTAssertEqual(pending.userCode, "ABCD-1234")
        let linked = try await client.authorize(pending)
        let restored = try JSONDecoder().decode(StudioGitHub.Credential.self, from: JSONEncoder().encode(linked))
        let rows = try await client.repositories(restored)
        XCTAssertEqual(rows.map(\.fullName), ["studio/meter"])
        XCTAssertEqual(rows.first?.branch, "stable")
        let delays = await replies.waits
        XCTAssertEqual(delays, [5, 5, 10])
        let requests = await replies.requests
        XCTAssertEqual(requests.count, 8)
        XCTAssertEqual(requests.last?.url?.path, "/user/installations/8/repositories")
        for r in requests.prefix(4) {
            XCTAssertEqual(r.url?.host, "github.com")
            XCTAssertNil(r.url?.query)
            XCTAssertNil(r.value(forHTTPHeaderField: "Authorization"))
            XCTAssertEqual(r.httpMethod, "POST")
            XCTAssertFalse(String(decoding: r.httpBody ?? Data(), as: UTF8.self).contains("client_secret"))
        }
        for r in requests.dropFirst(4) {
            XCTAssertEqual(r.url?.host, "api.github.com")
            XCTAssertTrue(r.value(forHTTPHeaderField: "Authorization")?.hasPrefix("Bearer ") == true)
            XCTAssertFalse(r.url?.absoluteString.contains("ghu_") == true)
            XCTAssertEqual(r.httpMethod, "GET")
        }
    }

    func testConnectionIsBoundToOneModulaAccountSessionAndRegistration() async throws {
        let client = api(GitHubReplies([(200, ticket), (200, token), (200, identity)]))
        let link = try await client.authorize(client.begin())
        let record = StudioGitHub.LinkedSession(credential: link, account: "account-a", session: "s1")
        XCTAssertTrue(record.matches("account-a", sessionID: "s1", clientID: config, now: now))
        XCTAssertFalse(record.matches("account-b", sessionID: "s1", clientID: config, now: now))
        XCTAssertFalse(record.matches("account-a", sessionID: "s2", clientID: config, now: now))
        XCTAssertFalse(record.matches("account-a", sessionID: "s1", clientID: "other", now: now))
        XCTAssertFalse(record.matches("account-a", sessionID: "s1", clientID: config, now: link.expires))
    }

    func testRevokedAndSwitchedGitHubUsersCannotListRepositories() async throws {
        for (status, data, failure) in [(401, "", StudioGitHub.Failure.expired),
                                        (200, #"{"id":70,"login":"another"}"#, .changed)] {
            let client = api(GitHubReplies([(200, ticket), (200, token), (200, identity), (status, data)]))
            let link = try await client.authorize(client.begin())
            await denied(failure) { _ = try await client.repositories(link) }
        }
    }

    func testUnconfiguredDeviceLoginNeverMakesARequest() async {
        let replies = GitHubReplies([])
        let client = StudioGitHub(clientID: "$(MODULA_GITHUB_CLIENT_ID)", send: { try await replies.send($0, $1) })
        await denied(.configuration) { _ = try await client.begin() }
        let requests = await replies.requests
        XCTAssertTrue(requests.isEmpty)
    }

    func testUntrustedDeviceSiteAndRedirectAreRejected() async {
        let foreign = ticket.replacingOccurrences(of: "github.com", with: "example.com")
        for (status, data) in [(200, foreign), (302, ticket), (200, String(repeating: "x", count: 16_385))] {
            let client = api(GitHubReplies([(status, data)]))
            await denied(.response) { _ = try await client.begin() }
        }
    }

    func testUserDenialAndExpiredDeviceCodeAreTerminal() async throws {
        for (error, failure) in [("access_denied", StudioGitHub.Failure.denied),
                                 ("expired_token", .expired), ("device_flow_disabled", .configuration)] {
            let replies = GitHubReplies([(200, ticket), (200, #"{"error":"\#(error)"}"#)])
            let client = api(replies)
            let pending = try await client.begin()
            await denied(failure) { _ = try await client.authorize(pending) }
            let count = await replies.requests.count
            XCTAssertEqual(count, 2)
        }
    }

    func testCancellingDeviceApprovalDoesNotExchangeCode() async throws {
        let replies = GitHubReplies([(200, ticket)])
        let client = StudioGitHub(clientID: config, send: { try await replies.send($0, $1) },
                                  wait: { _ in throw CancellationError() })
        let pending = try await client.begin()
        do { _ = try await client.authorize(pending); XCTFail("Cancelled") }
        catch is CancellationError {}
        let count = await replies.requests.count
        XCTAssertEqual(count, 1)
    }

    func testReadPublicManifestNeverSendsAnyCredential() async throws {
        let data = #"{"schema":"modula.product.1.0","identity":{"id":"org.studio.meter","displayName":"Meter","kind":"module","version":"1.0.0"},"publisher":{"id":"studio"},"source":{"provider":"github","repository":"studio/meter"}}"#
        let replies = GitHubReplies([(200, repo), (200, repo), (200, data), (200, repo),
                                     (200, data.replacingOccurrences(of: "studio/meter", with: "other/meter"))])
        let client = api(replies)
        let selection = try await client.resolve("https://github.com/studio/meter.git")
        let items = try await client.manifests(for: selection, using: nil)
        XCTAssertEqual(items.map(\.id), ["org.studio.meter"])
        await denied(.manifest) { _ = try await client.manifests(for: selection, using: nil) }
        let requests = await replies.requests
        XCTAssertEqual(requests.last?.url?.path, "/repos/studio/meter/contents/modula.product.json")
        XCTAssertTrue(requests.allSatisfy { $0.value(forHTTPHeaderField: "Authorization") == nil && $0.httpMethod == "GET" })
    }

    func testChangedDefaultBranchStopsImportBeforeReadingContent() async throws {
        let replies = GitHubReplies([(200, repo), (200, repo.replacingOccurrences(of: "stable", with: "main"))])
        let client = api(replies)
        let selected = try await client.resolve("studio/meter")
        await denied(.changed) { _ = try await client.manifests(for: selected, using: nil) }
        let count = await replies.requests.count
        XCTAssertEqual(count, 2)
    }

    func testBrowsePublicOwnerWithoutLeakingCredentialsOrAcceptingPrivateEntries() async throws {
        let privateRepo = repo.replacingOccurrences(of: #""private":false"#, with: #""private":true"#)
            .replacingOccurrences(of: "studio/meter", with: "studio/internal")
        let replies = GitHubReplies([(200, "[\(repo),\(privateRepo)]")])
        let client = api(replies)
        let items = try await client.publicRepositories(owner: "studio")
        XCTAssertEqual(items.map(\.fullName), ["studio/meter"])
        await denied(.repository) { _ = try await client.publicRepositories(owner: "../other") }
        let requests = await replies.requests
        XCTAssertEqual(requests.count, 1)
        XCTAssertEqual(requests.first?.url?.path, "/users/studio/repos")
        XCTAssertNil(requests.first?.value(forHTTPHeaderField: "Authorization"))
    }

    func testSourceFieldsKeepTheGitHubRepositoryIDAndReviewedBranch() async throws {
        let client = api(GitHubReplies([(200, repo)]))
        let found = try await client.resolve("studio/meter")
        let fields = try StudioGitHub.sourceFields(repository: found.fullName, branch: found.branch, selected: found)
        XCTAssertEqual(fields["repositoryId"], .string("12"))
        XCTAssertEqual(fields["defaultBranch"], .string("stable"))
        XCTAssertThrowsError(try StudioGitHub.sourceFields(repository: found.fullName, branch: "main", selected: found))
        XCTAssertThrowsError(try StudioGitHub.sourceFields(repository: "other/meter", branch: found.branch, selected: found))
        let manual = try StudioGitHub.sourceFields(repository: "other/meter", branch: "dev", selected: nil)
        XCTAssertNil(manual["repositoryId"])
    }

    func testControlProofUsesTheExactCommitAndRejectsChangedSource() async throws {
        let proof = Data(#"{"productId":"org.studio.meter","sourceConnectionId":"src1","challenge":"unique-proof"}"#.utf8)
        let file = #"{"type":"file","encoding":"base64","size":\#(proof.count),"content":"\#(proof.base64EncodedString())"}"#
        let sha = String(repeating: "1", count: 40)
        let commit = #"{"sha":"\#(sha)"}"#
        let replies = GitHubReplies([(200, repo), (200, commit), (200, file),
                                     (200, repo), (200, commit), (200, file), (200, repo)])
        let client = api(replies)
        var row: [String: JSONValue] = [
            "provider": .string("github"), "state": .string("ACTIVE"), "product_id": .string("org.studio.meter"),
            "source_connection_id": .string("src1"), "repository": .string("studio/meter"),
            "default_branch": .string("releases/v2"), "repository_id": .string("12"),
            "signing_challenge": .string("unique-proof")
        ]
        let actual = try await client.checkProof(.object(row), productID: "org.studio.meter", credential: nil)
        XCTAssertEqual(actual, sha)
        row["signing_challenge"] = .string("replaced")
        await denied(.proof) { _ = try await client.checkProof(.object(row), productID: "org.studio.meter", credential: nil) }
        row["repository_id"] = .string("90")
        await denied(.changed) { _ = try await client.checkProof(.object(row), productID: "org.studio.meter", credential: nil) }
        let requests = await replies.requests
        XCTAssertEqual(requests.count, 7)
        XCTAssertEqual(requests[2].url?.query, "ref=" + sha)
        XCTAssertTrue(requests.allSatisfy { $0.httpMethod == "GET" && !$0.url!.absoluteString.contains("unique-proof") })
    }
}
