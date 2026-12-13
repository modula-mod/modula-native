import CryptoKit
import XCTest
@testable import Modula

/// Dimon wallet pins: the Go chain's published address vectors, the
/// parser's refusals, the age gate failing closed, Keychain custody,
/// the account-change purge, and the bridge linking bytes.
final class DimonWalletTests: XCTestCase {
    private var accountId: String!

    override func setUp() {
        super.setUp()
        accountId = "dimon-tests-\(UUID().uuidString)"
    }

    override func tearDown() {
        try? DimonWalletStore(accountId: accountId).deleteWallet()
        super.tearDown()
    }

    private func data(hex: String) -> Data {
        var data = Data()
        var index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 2)
            data.append(UInt8(hex[index..<next], radix: 16)!)
            index = next
        }
        return data
    }

    // MARK: Go vectors (chain/dimon/dimon_test.go, TestAddressVectors)

    func testGoAddressVectors() throws {
        let vectors = [
            ("03a107bff3ce10be1d70dd18e74bc09967e4d6309ba50d5f1ddc8664125531b8",
             "dmn1affxgegp7tu5khqf6qvsood5sm6nerjym7agzab7wmihhjpykcipq7xh3h5q"),
            ("29acbae141bccaf0b22e1a94d34d0bc7361e526d0bfe12c89794bc9322966dd7",
             "dmn1ah4vlcgqsgynhpzhc5kjdjdgz4woume4vf55ip3v7uz62pg3aoynrlc6vuoq"),
            ("2543b92ff1095511476adc8369db6ddc933665a11978dda1404ee1066ca9559d",
             "dmn1aeuifyowdv6xxtx7w353sq36z5hnshmua7wrzdf2e3wpbddgqrui2vygkf6a"),
        ]
        for (publicKeyHex, want) in vectors {
            let got = try DimonAddress.fromPublicKey(data(hex: publicKeyHex))
            XCTAssertEqual(got, want)
            XCTAssertEqual(got.count, 64)
            XCTAssertEqual(try DimonAddress.parse(got), DimonAddress.versionSingleSigner)
        }
        // The Go multisig vector parses as version 0x02.
        XCTAssertEqual(
            try DimonAddress.parse("dmn1ai4uqfehf4xfduowlrolp2yckyj6atnjqcali33u2mzizota26chbkyk3fja"),
            DimonAddress.versionMultisig)
    }

    func testAddressRejects() throws {
        let good = "dmn1affxgegp7tu5khqf6qvsood5sm6nerjym7agzab7wmihhjpykcipq7xh3h5q"
        var flipped = Array(good)
        flipped[10] = flipped[10] == "z" ? "y" : "z"
        var trailing = Array(good)
        trailing[63] = "b" // non-zero padding bits where Go wrote canonical
        let bad = ["", String(good.dropLast()), good + "a", good.uppercased(),
                   "dmn2" + good.dropFirst(4), String(flipped), String(trailing),
                   "0x" + String(repeating: "ab", count: 20)]
        for address in bad { XCTAssertFalse(DimonAddress.isValid(address), address) }
        XCTAssertThrowsError(try DimonAddress.fromPublicKey(Data(repeating: 1, count: 31)))
    }

    // MARK: Age gate

    func testAgeGateFailsClosedToday() {
        // No verified-age signal exists in native, and the NORMAL path
        // refuses unknown and minor in every build, Debug included.
        XCTAssertEqual(DimonAgeGate.current(), .unknown)
        for gate in [DimonAgeGate.unknown, .minor] {
            let store = DimonWalletStore(accountId: accountId, ageGate: gate)
            XCTAssertThrowsError(try store.createWallet()) {
                XCTAssertEqual($0 as? DimonWalletStore.Failure, .ageGateClosed)
            }
            XCTAssertNil(try store.wallet())
        }
    }

    func testCreationPolicyTable() {
        typealias Policy = DimonWalletCreationPolicy
        // Verified adult: both builds. Minor: neither, ever.
        for build in [Policy.BuildConfiguration.debug, .release] {
            XCTAssertTrue(Policy.allowsCreation(ageGate: .verifiedAdult, build: build))
            XCTAssertFalse(Policy.allowsCreation(ageGate: .minor, build: build))
        }
        // Unknown in Release: refused. This is the pin that matters —
        // the tests run in Debug, so the pure table is what proves the
        // Release refusal.
        XCTAssertFalse(Policy.allowsCreation(ageGate: .unknown, build: .release))
        #if DEBUG
        XCTAssertTrue(Policy.allowsCreation(ageGate: .unknown, build: .debug))
        #else
        // Compiled without DEBUG, even being handed .debug refuses:
        // no bypass exists in the binary to reach.
        XCTAssertFalse(Policy.allowsCreation(ageGate: .unknown, build: .debug))
        #endif
    }

    #if DEBUG
    func testDebugTestWalletUnknownOnly() throws {
        // A known minor is refused in Debug too, and nothing is stored.
        let minor = DimonWalletStore(accountId: accountId, ageGate: .minor)
        XCTAssertThrowsError(try minor.createDebugTestWallet()) {
            XCTAssertEqual($0 as? DimonWalletStore.Failure, .ageGateClosed)
        }
        XCTAssertNil(try minor.wallet())
        // A verified adult uses the normal path, not the Debug one.
        let adult = DimonWalletStore(accountId: accountId + "-adult", ageGate: .verifiedAdult)
        defer { try? adult.deleteWallet() }
        XCTAssertThrowsError(try adult.createDebugTestWallet()) {
            XCTAssertEqual($0 as? DimonWalletStore.Failure, .ageGateClosed)
        }
        // Unknown age: one real key, a valid dmn1 address, persisted in
        // the same Keychain store, never silently replaced.
        let store = DimonWalletStore(accountId: accountId, ageGate: .unknown)
        let created = try store.createDebugTestWallet()
        XCTAssertTrue(DimonAddress.isValid(created.address))
        XCTAssertEqual(try store.wallet(), created)
        XCTAssertThrowsError(try store.createDebugTestWallet()) {
            XCTAssertEqual($0 as? DimonWalletStore.Failure, .walletAlreadyExists)
        }
    }
    #endif

    // MARK: Custody, purge, linking

    func testCreatePersistsRefusesReplacementAndPurges() throws {
        let store = DimonWalletStore(accountId: accountId, ageGate: .verifiedAdult)
        let created = try store.createWallet()
        XCTAssertTrue(DimonAddress.isValid(created.address))
        XCTAssertEqual(try store.wallet(), created)
        XCTAssertThrowsError(try store.createWallet()) {
            XCTAssertEqual($0 as? DimonWalletStore.Failure, .walletAlreadyExists)
        }
        // Account-keyed: another account sees no wallet.
        XCTAssertNil(try DimonWalletStore(accountId: accountId + "-other").wallet())
        // The central account-change purge deletes the key through its
        // DEFAULT dimonWalletPurge (not injected here, so the default
        // parameter itself is pinned).
        AccountScopedDefaultsPurge.purge(
            defaults: UserDefaults(suiteName: "dimon-tests-\(UUID().uuidString)")!,
            widgetDefaults: nil, diskDirectories: [],
            temporaryDirectory: FileManager.default.temporaryDirectory,
            spotlightPurge: {})
        XCTAssertNil(try store.wallet())
    }

    func testLinkChallengeBytesAndSignature() throws {
        let store = DimonWalletStore(accountId: accountId, ageGate: .verifiedAdult)
        let wallet = try store.createWallet()
        let fields = DimonLinkChallenge.Fields(
            chainID: "dimon-devnet-1", subjectRef: "subject-1", address: wallet.address,
            nonce: String(repeating: "ab", count: 16), expiresAtMilliseconds: 1_800_000_000_000)
        let bytes = try DimonLinkChallenge.bytes(for: fields)
        XCTAssertEqual(bytes.filter { $0 == 0 }.count, 5)
        XCTAssertTrue(bytes.starts(with: Data("modula-dimon-link-v1".utf8)))
        let signature = try store.signLinkChallenge(fields)
        let publicKey = try Curve25519.Signing.PublicKey(rawRepresentation: wallet.publicKey)
        XCTAssertTrue(publicKey.isValidSignature(signature, for: bytes))
        // Another network, a short nonce and a control character refuse.
        for bad in [
            DimonLinkChallenge.Fields(chainID: "dimon-mainnet", subjectRef: "s", address: wallet.address,
                                      nonce: fields.nonce, expiresAtMilliseconds: 1),
            DimonLinkChallenge.Fields(chainID: "dimon-devnet-1", subjectRef: "s", address: wallet.address,
                                      nonce: "ab", expiresAtMilliseconds: 1),
            DimonLinkChallenge.Fields(chainID: "dimon-devnet-1", subjectRef: "s\u{0}x", address: wallet.address,
                                      nonce: fields.nonce, expiresAtMilliseconds: 1),
            // 65 Swift characters but 130 UTF-16 units: the bridge JS
            // length limit (128) must refuse it here too.
            DimonLinkChallenge.Fields(chainID: "dimon-devnet-1", subjectRef: String(repeating: "😀", count: 65),
                                      address: wallet.address, nonce: fields.nonce, expiresAtMilliseconds: 1),
        ] { XCTAssertThrowsError(try DimonLinkChallenge.bytes(for: bad)) }
    }

    func testDeleteWallet() throws {
        let store = DimonWalletStore(accountId: accountId, ageGate: .verifiedAdult)
        try store.createWallet()
        try store.deleteWallet()
        XCTAssertNil(try store.wallet())
    }
}
