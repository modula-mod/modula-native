import XCTest
@testable import Modula

/// Series 2 presentation metadata remains local; signed packages and ownership are server-authoritative.
@MainActor
final class MOL06MarketplaceTests: XCTestCase {
    private func registry() throws -> MolibooCharacterRegistry {
        try XCTUnwrap(MolibooRegistryStore.bundled)
    }

    func testMarketplaceListsOnlyNonPurchasableDrafts() throws {
        let registry = try registry()
        let drafts = MolibooMarketplaceFacts.drafts(in: registry)
        XCTAssertEqual(drafts.map(\.number), Array(116...215))
        XCTAssertTrue(drafts.allSatisfy { $0.availability == "draft" && !$0.purchasable })
        XCTAssertEqual(MolibooMarketplaceFacts.families(in: registry).count, 10)
        XCTAssertFalse(MolibooMarketplaceFacts.purchaseTitle.isEmpty)
        XCTAssertTrue(MolibooMarketplaceFacts.purchaseReason.lowercased().contains("signed"))
        XCTAssertTrue(MolibooMarketplaceFacts.purchaseReason.lowercased().contains("owned"))
        XCTAssertFalse(MolibooMarketplaceFacts.stickersReason.isEmpty)
        let tideborn = MolibooMarketplaceFacts.showing(drafts, family: "tideborn", search: "", families: registry.families)
        XCTAssertEqual(tideborn.map(\.number), Array(116...125))
        XCTAssertEqual(MolibooMarketplaceFacts.showing(drafts, family: nil, search: "brinlo", families: registry.families).map(\.key), ["brinlo"])
        XCTAssertTrue(MolibooMarketplaceFacts.showing(drafts, family: nil, search: "101", families: registry.families).isEmpty, "concept number 101 is Kringle, not a Series 2 draft")
    }

    func testInstalledPortraitIsReadWholeAndTraversalIsRefused() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("moliboo-market-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = MolibooPackageStore(root: root)
        let package = "moliboo.character.116"
        let dir = store.versionDir(package, "0.1.0")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let bytes = Data("full-portrait".utf8)
        try bytes.write(to: dir.appendingPathComponent("portrait.png"))
        try store.writeIndex(MolibooPackageIndex(packageId: package, active: "0.1.0", previous: nil, history: ["0.1.0"]))
        XCTAssertEqual(store.activeMedia(packageId: package, path: "portrait.png"), bytes)
        XCTAssertNil(store.activeMedia(packageId: package, path: "../portrait.png"))
        XCTAssertNil(store.activeMedia(packageId: package, path: "/etc/passwd.png"))
        XCTAssertNil(store.activeMedia(packageId: "moliboo.character.117", path: "portrait.png"))
    }
}

/// Audit 11: dependency and permission fetch failures on the module page are
/// their own state - "couldn't verify" with retry, last verified preserved,
/// never an empty list or a local guess. Read UI only; the install gates
/// re-verify on the server and none of this touches them.
@MainActor
final class ModuleDetailVerificationTests: XCTestCase {
    private func resolution(state: String) throws -> ModuleDependencyResolution {
        let json = """
        {"moduleId":"modula.example","dependencies":[
          {"moduleId":"modula.dep","state":"\(state)","resolvedVersion":"1.2.0"}]}
        """
        return try JSONDecoder().decode(ModuleDependencyResolution.self, from: Data(json.utf8))
    }

    func testFailureIsNotEmptyAndRetryCanSucceed() {
        var fetch = ModuleDetailFetch<[String]>()
        let first = fetch.begin(subject: "modula.example")
        fetch.fail(attempt: first)
        XCTAssertTrue(fetch.failed(for: "modula.example"))
        XCTAssertNil(fetch.lastVerified(for: "modula.example"), "failed is not an empty grant list")
        let retry = fetch.begin(subject: "modula.example")
        XCTAssertTrue(fetch.isLoading(for: "modula.example"))
        fetch.succeed([], attempt: retry)
        XCTAssertFalse(fetch.failed(for: "modula.example"))
        XCTAssertEqual(fetch.lastVerified(for: "modula.example"), [], "a verified empty list is a real answer")
    }

    func testFailureKeepsTheLastVerifiedValue() {
        var fetch = ModuleDetailFetch<[String]>()
        let attempt1 = fetch.begin(subject: "modula.example")
        fetch.succeed(["storage.read"], attempt: attempt1)
        let attempt2 = fetch.begin(subject: "modula.example")
        fetch.fail(attempt: attempt2)
        XCTAssertTrue(fetch.failed(for: "modula.example"))
        XCTAssertEqual(fetch.lastVerified(for: "modula.example"), ["storage.read"])
    }

    func testLateAndForeignAnswersNeverWrite() {
        var fetch = ModuleDetailFetch<[String]>()
        let slow = fetch.begin(subject: "modula.example")
        let retry = fetch.begin(subject: "modula.example")
        fetch.succeed(["fresh"], attempt: retry)
        fetch.succeed(["stale"], attempt: slow)
        fetch.fail(attempt: slow)
        XCTAssertEqual(fetch.lastVerified(for: "modula.example"), ["fresh"])
        XCTAssertFalse(fetch.failed(for: "modula.example"))
        // Another module starts clean and the old module reads as unknown.
        _ = fetch.begin(subject: "modula.other")
        XCTAssertNil(fetch.lastVerified(for: "modula.other"))
        XCTAssertNil(fetch.lastVerified(for: "modula.example"))
        XCTAssertFalse(fetch.failed(for: "modula.example"))
    }

    func testCancellationIsNotAFailure() {
        var fetch = ModuleDetailFetch<[String]>()
        let attempt3 = fetch.begin(subject: "modula.example")
        fetch.cancel(attempt: attempt3)
        XCTAssertFalse(fetch.failed(for: "modula.example"))
        XCTAssertFalse(fetch.isLoading(for: "modula.example"))
    }

    func testDependencyWordsOnlyComeFromAVerifiedResolution() throws {
        var fetch = ModuleDetailFetch<ModuleDependencyResolution>()
        XCTAssertEqual(fetch.dependencyStateText(subject: "modula.example", moduleId: "modula.dep"), "Checking…")
        let attempt4 = fetch.begin(subject: "modula.example")
        fetch.fail(attempt: attempt4)
        XCTAssertEqual(fetch.dependencyStateText(subject: "modula.example", moduleId: "modula.dep"), "Couldn’t verify",
                       "a failed fetch must not read as Unavailable or Installed")
        let attempt5 = fetch.begin(subject: "modula.example")
        fetch.succeed(try resolution(state: "satisfied"), attempt: attempt5)
        XCTAssertEqual(fetch.dependencyStateText(subject: "modula.example", moduleId: "modula.dep"), "Installed")
        XCTAssertEqual(fetch.dependencyStateText(subject: "modula.example", moduleId: "modula.missing"), "Couldn’t verify",
                       "a dependency the answer omits is unknown, not guessed")
        // A later failure keeps the verified words under the notice.
        let attempt6 = fetch.begin(subject: "modula.example")
        fetch.fail(attempt: attempt6)
        XCTAssertEqual(fetch.dependencyStateText(subject: "modula.example", moduleId: "modula.dep"), "Installed")
        let attempt7 = fetch.begin(subject: "modula.example")
        fetch.succeed(try resolution(state: "unavailable"), attempt: attempt7)
        XCTAssertEqual(fetch.dependencyStateText(subject: "modula.example", moduleId: "modula.dep"), "Unavailable",
                       "Unavailable only when the server actually said so")
        let attempt8 = fetch.begin(subject: "modula.example")
        fetch.succeed(try resolution(state: "someFutureState"), attempt: attempt8)
        XCTAssertEqual(fetch.dependencyStateText(subject: "modula.example", moduleId: "modula.dep"), "Couldn’t verify")
    }

    func testMalformedGrantsThrowInsteadOfReadingAsNoneGranted() throws {
        func descriptor(_ capabilities: JSONValue?) -> JSONValue {
            var review: [String: JSONValue] = [:]
            if let capabilities { review["effectiveCapabilities"] = capabilities }
            return .object(["permissionReview": .object(review)])
        }
        XCTAssertEqual(try GreenfieldClient.grantedPermissions(from: descriptor(.array([.string("storage.read")]))),
                       ["storage.read"])
        XCTAssertEqual(try GreenfieldClient.grantedPermissions(from: descriptor(.array([]))), [],
                       "an empty array honestly means nothing granted")
        XCTAssertThrowsError(try GreenfieldClient.grantedPermissions(from: descriptor(nil)))
        XCTAssertThrowsError(try GreenfieldClient.grantedPermissions(from: descriptor(.string("storage.read"))))
        XCTAssertThrowsError(try GreenfieldClient.grantedPermissions(from: descriptor(.array([.string("a"), .number(1)]))))
        XCTAssertThrowsError(try GreenfieldClient.grantedPermissions(from: .object([:])))
    }
}
